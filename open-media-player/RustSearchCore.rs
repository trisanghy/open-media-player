// OMP experimental ARM64 library search kernel. No external dependencies.
// Swift owns normalization, Unicode semantics, library state and memory.
// SPDX-License-Identifier: GPL-3.0-or-later
fn words(s: &[u8]) -> Vec<&[u8]> {
    s.split(|c| !c.is_ascii_alphanumeric()).filter(|w| !w.is_empty()).collect()
}
fn contains(hay: &[u8], needle: &[u8]) -> bool {
    needle.is_empty() || (needle.len() <= hay.len() && hay.windows(needle.len()).any(|w| w == needle))
}
fn one_typo(a: &[u8], b: &[u8]) -> bool {
    if a.len().abs_diff(b.len()) > 1 { return false; }
    if a.len() == b.len() {
        let (mut first, mut second, mut n) = (0, 0, 0);
        for (i, (x, y)) in a.iter().zip(b.iter()).enumerate() {
            if x != y {
                n += 1;
                if n == 1 { first = i; }
                else if n == 2 { second = i; }
                else { return false; }
            }
        }
        return n <= 1 || (second == first + 1 && a[first] == b[second] && a[second] == b[first]);
    }
    let (short, long) = if a.len() < b.len() { (a, b) } else { (b, a) };
    let (mut i, mut j, mut skipped) = (0, 0, false);
    while i < short.len() && j < long.len() {
        if short[i] == long[j] { i += 1; j += 1; }
        else if skipped { return false; }
        else { skipped = true; j += 1; }
    }
    true
}
fn rank(hay: &[u8], needle: &[u8]) -> i32 {
    // Reject non-printable/non-ASCII input rather than approximating Swift's
    // Unicode Character behavior. Swift will run the original implementation.
    if hay.iter().chain(needle).any(|&b| !(32..=126).contains(&b)) { return -2; }
    if contains(hay, needle) { return 0; }
    let parts = words(needle);
    if parts.is_empty() { return -1; }
    let ws = words(hay);
    if ws.is_empty() { return -1; }
    let abbreviation: Vec<u8> = parts.iter().flat_map(|w| w.iter().copied()).collect();
    let n = abbreviation.len();
    if parts.len() == 1 || parts.iter().all(|w| w.len() == 1) {
        let initials: Vec<u8> = ws.iter().map(|w| w[0]).collect();
        if n >= 2 && contains(&initials, &abbreviation) { return 0; }
        if (4..=32).contains(&n) {
            for len in (n - 1)..=(n + 1) {
                if len <= initials.len() && initials.windows(len).any(|w| one_typo(w, &abbreviation)) {
                    return 1;
                }
            }
        }
    }
    if parts.len() > ws.len() || n < 4 { return -1; }
    for window in ws.windows(parts.len()) {
        let mut errors = 0;
        let mut valid = true;
        for (&word, &part) in window.iter().zip(parts.iter()) {
            if word == part { continue; }
            if errors == 0 && part.len() >= 3 && word.len() >= 3 && one_typo(word, part) { errors += 1; }
            else { valid = false; break; }
        }
        if valid { return errors; }
    }
    -1
}
/// Borrowed buffers are valid for this synchronous call only.
/// 0/1=match, -1=no match, -2=use original Swift algorithm.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_search_rank(hay: *const u8, hlen: usize, needle: *const u8, nlen: usize) -> i32 {
    if hlen > 1_048_576 || nlen > 4096 || (hlen != 0 && hay.is_null()) || (nlen != 0 && needle.is_null()) { return -2; }
    let h = if hlen == 0 { &[] } else { unsafe { std::slice::from_raw_parts(hay, hlen) } };
    let n = if nlen == 0 { &[] } else { unsafe { std::slice::from_raw_parts(needle, nlen) } };
    rank(h, n)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn literal_and_fuzzy() {
        assert_eq!(rank(b"nhung buc tranh mau", b"nbtm"), 0);
        assert_eq!(rank(b"nhung buc tranh mau", b"nbmt"), 1);
        assert_eq!(rank(b"nhung buc tranh mau", b"nhugn buc"), 1);
        assert_eq!(rank(b"nhung buc tranh mau", b"nhung bc"), -1);
        assert_eq!(rank(b"duong ve nha", b"duon ve nha"), 1);
        assert_eq!(rank(b"abc", b""), 0);
        assert_eq!(rank("東京".as_bytes(), b"abc"), -2);
    }
}

// Independent library and playlist candidates; borrowed memory, no thread pool.
unsafe fn ascii_input<'a>(p:*const u8,n:usize,limit:usize)->Option<&'a [u8]> {
    if n>limit || (n!=0 && p.is_null()) {return None;}
    let s=if n==0 {&[]} else {unsafe{std::slice::from_raw_parts(p,n)}};
    if !s.is_ascii(){return None;} Some(s)
}
#[no_mangle]
pub unsafe extern "C" fn omp_rust_hls_prefix(p:*const u8,n:usize)->i32 {
    let Some(s)=ascii_input(p,n,25*1024*1024) else {return -2;};
    for line in s.split(|&b| matches!(b,b'\n'|b'\r'|0x0b|0x0c)){
        let line=line.iter().position(|&b| b!=b' ' && b!=b'\t').map(|i| &line[i..]).unwrap_or(&[]);
        if line.get(..7).map_or(false,|x|x.eq_ignore_ascii_case(b"#EXT-X-")){return 1;}
    }
    0
}
#[no_mangle]
pub unsafe extern "C" fn omp_rust_extinf_comma(p:*const u8,n:usize)->i32 {
    let Some(s)=ascii_input(p,n,1_048_576) else {return -2;};
    let mut quoted=false;
    for (i,&b) in s.iter().enumerate(){
        if b==b'"'{quoted=!quoted;}else if b==b',' && !quoted{return i as i32;}
    } -1
}
#[no_mangle]
pub unsafe extern "C" fn omp_rust_media_extension(p:*const u8,n:usize)->i32 {
    let Some(s)=ascii_input(p,n,256) else {return -2;};
    match s {
      b"mp4"|b"mkv"|b"mov"|b"avi"|b"webm"|b"m4v"|b"ts"|b"mpeg"|b"mpg"|b"wmv"|b"flv"|b"vob"|b"m2ts"|b"3gp"|b"ogv"|b"iso"=>0,
      b"mp3"|b"flac"|b"wav"|b"aac"|b"m4a"|b"ogg"|b"opus"|b"aiff"|b"aif"|b"wma"|b"alac"|b"ape"|b"mka"|b"mid"|b"wv"|b"tta"|b"tak"|b"aifc"|b"caf"|b"w64"|b"dsf"|b"dff"|b"thd"|b"oga"=>1,
      b"jpg"|b"jpeg"|b"png"|b"heic"|b"heif"|b"gif"|b"tiff"|b"tif"|b"bmp"|b"webp"=>2,
      b"m3u"|b"m3u8"=>3,_=>-1,
    }
}
