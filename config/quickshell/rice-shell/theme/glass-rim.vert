#version 440

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 qt_TexCoord0;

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

void main() {
    vec2 stripSize = surfaceSize + 2.0 * shadowMargin;
    float inset = ceil(max(10.0, cornerRadius)) + 1.0;
    float top = panelWeight > 0.0 ? max(inset, 135.0) : inset;
    vec2 innerMin = vec2(inset, top) + shadowMargin;
    vec2 innerMax = surfaceSize - inset + shadowMargin;

    // A collapsed hole is a full quad for small capsules and frosted glass.
    if (wallpaperWeight != 0.0 || any(lessThanEqual(innerMax, innerMin))) {
        innerMin = stripSize * 0.5;
        innerMax = innerMin;
    }

    // Turn the GridMesh's two rows into closed, matching rectangle contours.
    int column = int(qt_MultiTexCoord0.x * 4.0 + 0.5);
    bool right = column == 1 || column == 2;
    bool bottom = column == 2 || column == 3;
    vec2 outer = vec2(right ? stripSize.x : 0.0, bottom ? stripSize.y : 0.0);
    vec2 inner = vec2(right ? innerMax.x : innerMin.x, bottom ? innerMax.y : innerMin.y);
    vec2 position = qt_MultiTexCoord0.y < 0.5 ? outer : inner;
    qt_TexCoord0 = position / stripSize;
    gl_Position = qt_Matrix * vec4(position, qt_Vertex.zw);
}
