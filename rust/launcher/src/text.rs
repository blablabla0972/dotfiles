use caseless::Caseless;
use unicode_normalization::{UnicodeNormalization, char::canonical_combining_class};

pub fn norm(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    text.chars()
        .default_case_fold()
        .map(|c| if c == 'đ' { 'd' } else { c })
        .nfd()
        .filter(|c| canonical_combining_class(*c) == 0)
        .collect()
}
pub fn fd_pattern(term: &str) -> String {
    let mut out = String::new();
    for c in term.chars() {
        let group = match c {
            'a' => "aàáảãạăằắẳẵặâầấẩẫậ",
            'e' => "eèéẻẽẹêềếểễệ",
            'i' => "iìíỉĩị",
            'o' => "oòóỏõọôồốổỗộơờớởỡợ",
            'u' => "uùúủũụưừứửữự",
            'y' => "yỳýỷỹỵ",
            'd' => "dđ",
            _ => {
                if "()[]{}?*+-|^$\\.&~# \t\n\r\u{0b}\u{0c}".contains(c) {
                    out.push('\\')
                }
                out.push(c);
                continue;
            }
        };
        out.push('[');
        out.push_str(group);
        out.push_str(r"]\p{M}*");
    }
    out
}
