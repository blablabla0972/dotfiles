#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform Material {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 surfaceSize;
    vec2 lightPosition;
    float cornerRadius;
    float wallpaperWeight;
    float shadowMargin;
    vec4 frostTone;
    vec4 sceneView;
    float panelWeight;
    float refractionWeight;
    vec4 qt_SubRect_wallpaperScene;
};
layout(binding = 1) uniform sampler2D wallpaperTexture;
layout(binding = 2) uniform sampler2D wallpaperScene;

float boxDistance(vec2 point, vec2 halfSize, float radius) {
    vec2 q = abs(point) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec3 wallpaperAt(vec2 uv) {
    return texture(wallpaperTexture, clamp(uv, 0.0, 1.0)).rgb;
}

vec3 glassBody(vec2 normal, float bend, float bevelWidth) {
    vec2 stripSize = surfaceSize + 2.0 * shadowMargin;
    // The narrow inward curve follows the DMS magnifying bevel.
    vec2 offset = -normal * (0.43 * bevelWidth * bend);
    vec2 uv = qt_TexCoord0 + offset / stripSize;
    vec3 scene = wallpaperAt(uv);
    if (bend > 0.03) {
        vec2 fringe = 0.14 * offset / stripSize;
        scene.r = wallpaperAt(uv - fringe).r;
        scene.b = wallpaperAt(uv + fringe).b;
    } else {
        vec2 stepSize = vec2(9.0) / stripSize;
        vec2 diagonal = 0.7071 * stepSize;
        vec2 opposite = vec2(-diagonal.x, diagonal.y);
        scene = 0.20 * scene
            + 0.15 * (wallpaperAt(uv + vec2(stepSize.x, 0.0)) + wallpaperAt(uv - vec2(stepSize.x, 0.0))
                      + wallpaperAt(uv + vec2(0.0, stepSize.y)) + wallpaperAt(uv - vec2(0.0, stepSize.y)))
            + 0.05 * (wallpaperAt(uv + diagonal) + wallpaperAt(uv - diagonal)
                      + wallpaperAt(uv + opposite) + wallpaperAt(uv - opposite));
    }

    scene = mix(scene, frostTone.rgb, 0.06 * (1.0 - bend));
    // Cap bright detail behind the fixed light ink while leaving the bevel clear.
    float readingBand = 1.0 - smoothstep(0.30, 0.43, abs(qt_TexCoord0.y - 0.5)
                                                        * stripSize.y / max(surfaceSize.y, 1.0));
    vec3 linear = mix(scene / 12.92, pow((scene + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), scene));
    float luminance = dot(linear, vec3(0.2126, 0.7152, 0.0722));
    linear *= mix(1.0, min(1.0, 0.099 / max(luminance, 0.0001)), readingBand);
    return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
               step(vec3(0.0031308), linear));
}

void main() {
    vec2 halfSize = max(surfaceSize * 0.5 - 0.4, vec2(0.0));
    vec2 position = qt_TexCoord0 * (surfaceSize + 2.0 * shadowMargin) - shadowMargin;
    vec2 centered = position - surfaceSize * 0.5;
    float radius = clamp(cornerRadius, 0.0, min(halfSize.x, halfSize.y));
    float distanceToEdge = boxDistance(centered, halfSize, radius);
    float coverage = 1.0 - smoothstep(-0.2, 0.6, distanceToEdge);

    if (distanceToEdge > 0.6) {
        float shadowDist = boxDistance(centered - vec2(0.0, 2.5), halfSize, radius);
        float depth = max(0.0, shadowDist);
        float alpha = wallpaperWeight * 0.26 * (1.0 - smoothstep(0.0, 6.2, depth))
            + panelWeight * 0.20 * (1.0 - smoothstep(0.0, 15.0, depth + 0.6));
        fragColor = vec4(0.0, 0.0, 0.0, alpha) * qt_Opacity;
        return;
    }
    float topLight = panelWeight * 0.065 * (1.0 - smoothstep(0.0, 135.0, position.y))
        * (1.0 - 0.56 * clamp(position.x / max(surfaceSize.x, 1.0), 0.0, 1.0));
    if (wallpaperWeight == 0.0 && distanceToEdge < (panelWeight > 0.0 ? -10.0 : -7.0)) {
        if (topLight <= 0.0) discard;
        fragColor = vec4(topLight) * qt_Opacity;
        return;
    }

    vec2 edge = abs(centered) - halfSize + radius;
    vec2 corner = max(edge, 0.0);
    vec2 axis = edge.x > edge.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    vec2 normal = (length(corner) > 0.0 ? normalize(corner) : axis) * sign(centered + 0.0001);
    float highlight = pow(max(0.0, dot(normal, vec2(-0.6, -0.8))), 1.8);
    float underside = max(0.0, dot(normal, vec2(0.6, 0.8)));
    float ridge = exp2(-3.0 * (distanceToEdge + 1.0) * (distanceToEdge + 1.0)) * coverage;
    float bevelWidth = min(surfaceSize.y * 0.28, 9.0);
    float bend = pow(clamp(1.0 + distanceToEdge / max(bevelWidth, 0.001), 0.0, 1.0), 1.5);

    vec4 body = vec4(0.0);
    if (wallpaperWeight > 0.0) {
        float alpha = coverage * wallpaperWeight;
        body = vec4(glassBody(normal, bend, bevelWidth) * alpha, alpha);
    }

    if (refractionWeight > 0.0 && bend > 0.0) {
        // Wayland keeps other clients' pixels private. Lens the known wallpaper only at the bevel.
        vec2 uv = sceneView.xy + (position - normal * (5.0 * bend)) * sceneView.zw;
        // Sample the image in Qt Quick's atlas without making a standalone copy.
        uv = qt_SubRect_wallpaperScene.xy
            + clamp(uv, 0.0, 1.0) * qt_SubRect_wallpaperScene.zw;
        vec3 scene = texture(wallpaperScene, uv).rgb;
        float alpha = coverage * bend * refractionWeight * (0.45 + 0.55 * highlight);
        body = vec4(scene * alpha, alpha) + body * (1.0 - alpha);
    }

    float shadow = ridge * underside * mix(0.28, 0.48, panelWeight);
    vec2 lightDelta = (position - lightPosition) / 48.0;
    float glow = step(0.0, lightPosition.x) * exp2(-dot(lightDelta, lightDelta));
    float shine = ridge * (0.05 + 0.36 * highlight + 0.17 * glow)
        + bend * (0.03 + 0.06 * highlight) * coverage;
    // A soft grazing reflection at the top, a tighter specular ridge at the bevel.
    shine = mix(shine, ridge * (0.025 + 0.25 * highlight) + topLight * coverage, panelWeight);
    vec4 shaded = vec4(0.0, 0.0, 0.0, shadow) + body * (1.0 - shadow);
    fragColor = (vec4(shine) + shaded * (1.0 - shine)) * qt_Opacity;
}
