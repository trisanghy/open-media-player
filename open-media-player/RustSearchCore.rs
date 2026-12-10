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

// Batch ranks keep borrowed buffers bounded, and return -2 for Swift fallback.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_rank_batch(p:*const u8,n:usize,ends:*const u32,count:usize,q:*const u8,qn:usize,out:*mut i32)->i32 {
    if count==0{return 0;}
    if count>256 || n>1_048_576 || qn>4096 || ends.is_null() || out.is_null() || (n!=0 && p.is_null()) || (qn!=0 && q.is_null()){return -1;}
    let s=if n==0{&[]}else{unsafe{std::slice::from_raw_parts(p,n)}};
    let needle=if qn==0{&[]}else{unsafe{std::slice::from_raw_parts(q,qn)}};
    let offsets=unsafe{std::slice::from_raw_parts(ends,count)};
    let result=unsafe{std::slice::from_raw_parts_mut(out,count)};
    let mut start=0;
    for (i,&end) in offsets.iter().enumerate(){
        let end=end as usize;
        if end<start || end>n{return -1;}
        result[i]=rank(&s[start..end],needle);
        start=end;
    }
    if start!=n{return -1;} 0
}
// Exact ASCII similarity using the same 160-character limit and threshold.
// Non-printable or Unicode input always uses Swift's grapheme semantics.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_similarity(a:*const u8,an:usize,b:*const u8,bn:usize,minimum:f64)->f64 {
    let Some(a)=ascii_input(a,an,4096) else{return -2.0;};
    let Some(b)=ascii_input(b,bn,4096) else{return -2.0;};
    if a.iter().chain(b).any(|&x|!(32..=126).contains(&x)) || !minimum.is_finite() || !(0.0..=1.0).contains(&minimum){return -2.0;}
    if a==b{return if a.is_empty(){0.0}else{1.0};}
    let x=&a[..a.len().min(160)];let y=&b[..b.len().min(160)];
    if x.is_empty() || y.is_empty(){return 0.0;}
    let den=x.len().max(y.len()) as f64;
    let mut start=0;let mut xe=x.len();let mut ye=y.len();
    while start<xe.min(ye) && x[start]==y[start]{start+=1;}
    while xe>start && ye>start && x[xe-1]==y[ye-1]{xe-=1;ye-=1;}
    let h=xe-start;let w=ye-start;
    if w==0 || h==0{return 1.0-w.max(h) as f64/den;}
    if minimum>0.0 && 1.0-w.abs_diff(h) as f64/den<minimum{return 0.0;}
    let mut prev=[0usize;161];let mut next=[0usize;161];
    for j in 0..=w{prev[j]=j;}
    for i in 0..h{
        next[0]=i+1;
        for j in 0..w{next[j+1]=(next[j]+1).min(prev[j+1]+1).min(prev[j]+usize::from(x[start+i]!=y[start+j]));}
        if minimum>0.0 && 1.0-(*next[..=w].iter().min().unwrap()) as f64/den<minimum{return 0.0;}
        std::mem::swap(&mut prev,&mut next);
    }
    let score=1.0-prev[w] as f64/den;
    if minimum>0.0 && score<minimum{0.0}else{score}
}
// Return byte offsets of regex-equivalent ASCII LRC tags. Swift owns text,
// decimal conversion, offsets and sorting. Unsupported input falls back.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_lrc_tags(p:*const u8,n:usize,out:*mut u32,cap:usize)->i32 {
    let Some(s)=ascii_input(p,n,65536) else{return -2;};
    if cap==0 || cap>64 || out.is_null(){return -2;}
    let result=unsafe{std::slice::from_raw_parts_mut(out,cap*3)};
    let mut i=0;let mut count=0;
    while i<s.len(){
        if s[i]!=b'['{i+=1;continue;}
        let start=i+1;let mut j=start;
        while j<s.len() && s[j].is_ascii_digit() && j-start<3{j+=1;}
        if j==start || s.get(j)!=Some(&b':'){i+=1;continue;}
        let colon=j;j+=1;
        if j+2>s.len() || !s[j..j+2].iter().all(u8::is_ascii_digit){i+=1;continue;}
        j+=2;
        if s.get(j)==Some(&b'.'){
            j+=1;let f=j;
            while j<s.len() && s[j].is_ascii_digit() && j-f<3{j+=1;}
            if j==f{i+=1;continue;}
        }
        if s.get(j)!=Some(&b']'){i+=1;continue;}
        if count==cap{return -2;}
        result[count*3]=start as u32;result[count*3+1]=colon as u32;result[count*3+2]=j as u32;
        count+=1;i=j+1;
    }
    count as i32
}
#[cfg(test)]
mod hybrid_v3_tests {
    use super::*;
    #[test] fn kernels() {unsafe{
        let hay=b"abcxyz";let ends=[3u32,6];let mut ranks=[0;2];
        assert_eq!(omp_rust_rank_batch(hay.as_ptr(),6,ends.as_ptr(),2,b"abc".as_ptr(),3,ranks.as_mut_ptr()),0);
        assert_eq!(ranks,[0,-1]);
        assert_eq!(omp_rust_similarity(b"abc".as_ptr(),3,b"axc".as_ptr(),3,0.0),1.0-1.0/3.0);
        assert_eq!(omp_rust_similarity(b"abc".as_ptr(),3,b"axc".as_ptr(),3,0.9),0.0);
        let tags=b"[01:02.345][2:03] text";let mut out=[0;6];
        assert_eq!(omp_rust_lrc_tags(tags.as_ptr(),tags.len(),out.as_mut_ptr(),2),2);
        assert_eq!(out,[1,3,10,12,13,16]);
    }}
}

// v4: stable first-occurrence map for printable ASCII keys only.
// Swift's canonical Unicode equality remains authoritative.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_first_indices(p:*const u8,n:usize,ends:*const u32,count:usize,out:*mut u32)->i32{
    if count==0{return 0;}
    if count>30000 || n>8*1024*1024 || ends.is_null() || out.is_null(){return -2;}
    let Some(s)=ascii_input(p,n,8*1024*1024) else{return -2;};
    if s.iter().any(|&b| !(32..=126).contains(&b)){return -2;}
    let offsets=unsafe{std::slice::from_raw_parts(ends,count)};
    let result=unsafe{std::slice::from_raw_parts_mut(out,count)};
    let mut seen=std::collections::HashMap::<&[u8],u32>::with_capacity(count);
    let mut start=0;
    for (i,&end) in offsets.iter().enumerate(){
        let end=end as usize;if end<start || end>n{return -2;}
        result[i]=*seen.entry(&s[start..end]).or_insert(i as u32);start=end;
    }
    if start!=n{return -2;} 0
}
// Full ASCII M3U lexical pass: trimmed byte ranges and token class.
// URL resolution, security checks, title/group semantics remain Swift.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_m3u_rows(p:*const u8,n:usize,out:*mut u32,cap:usize)->i32{
    let Some(s)=ascii_input(p,n,25*1024*1024) else{return -2;};
    if s.iter().any(|&b| !(32..=126).contains(&b) && !matches!(b,b'\r'|b'\n'|b'\t')){return -2;}
    if cap>100000 || (cap!=0 && out.is_null()){return -2;}
    let result=if cap==0{&mut []}else{unsafe{std::slice::from_raw_parts_mut(out,cap*3)}};
    let mut count=0;let mut pos=0;
    while pos<s.len(){
        let mut end=pos;while end<s.len() && !matches!(s[end],b'\r'|b'\n'){end+=1;}
        let mut lo=pos;let mut hi=end;
        while lo<hi && matches!(s[lo],b' '|b'\t'){lo+=1;}
        while hi>lo && matches!(s[hi-1],b' '|b'\t'){hi-=1;}
        if lo<hi {
            let line=&s[lo..hi];
            let kind=if line.get(..8).map_or(false,|v|v.eq_ignore_ascii_case(b"#EXTINF:")){1}
                else if line.get(..8).map_or(false,|v|v.eq_ignore_ascii_case(b"#EXTGRP:")){2}
                else if line[0]==b'#'{0}else{3};
            if kind!=0{
                if count==cap{return -2;}
                result[count*3]=lo as u32;result[count*3+1]=hi as u32;result[count*3+2]=kind;
                count+=1;
            }
        }
        pos=end.saturating_add(1);
    }
    count as i32
}
// Canonical SRT timestamp line, with explicit fallback for nonstandard
// whitespace, Unicode and other valid patterns. Swift owns ASS styling.
#[no_mangle]
pub unsafe extern "C" fn omp_rust_srt_header(p:*const u8,n:usize,out:*mut u32)->i32{
    let Some(s)=ascii_input(p,n,65536) else{return -2;};
    if out.is_null(){return -2;}
    let Some(first)=s.iter().position(|&x|x==b'\n') else{return -2;};
    let mut pos=0;
    if first>0 && s[..first].iter().all(u8::is_ascii_digit){pos=first+1;}
    let Some(rel_end)=s[pos..].iter().position(|&x|x==b'\n') else{return -2;};
    let end=pos+rel_end;
    let line=&s[pos..end];
    // Strict 00:00:00,000 --> 00:00:00,000 only; all other cases regex.
    if line.len()!=29 || &line[12..17]!=b" --> "{return -2;}
    fn stamp(x:&[u8])->Option<[u32;4]>{
        if x.len()!=12 || x[2]!=b':' || x[5]!=b':' || !matches!(x[8],b','|b'.'){return None;}
        fn num(s:&[u8])->Option<u32>{let mut v=0;for &x in s{if !x.is_ascii_digit(){return None;}v=v*10+(x-b'0') as u32;}Some(v)}
        Some([num(&x[..2])?,num(&x[3..5])?,num(&x[6..8])?,num(&x[9..12])?])
    }
    let Some(a)=stamp(&line[..12]) else{return -2;};
    let Some(b)=stamp(&line[17..]) else{return -2;};
    let o=unsafe{std::slice::from_raw_parts_mut(out,9)};
    o[..4].copy_from_slice(&a);o[4..8].copy_from_slice(&b);o[8]=(end+1) as u32;1
}
#[cfg(test)]
mod v4_tests {
    use super::*;
    #[test] fn stable_keys_and_lexers(){unsafe{
        let b=b"abb";let e=[1u32,2,3];let mut o=[0u32;3];
        assert_eq!(omp_rust_first_indices(b.as_ptr(),3,e.as_ptr(),3,o.as_mut_ptr()),0);assert_eq!(o,[0,1,1]);
        let m=b"#EXTM3U\n #EXTINF:-1,A\r\nhttps://example.invalid/a\n";let mut rows=[0u32;6];
        assert_eq!(omp_rust_m3u_rows(m.as_ptr(),m.len(),rows.as_mut_ptr(),2),2);assert_eq!(rows[2],1);assert_eq!(rows[5],3);
        let s=b"1\n00:01:02,345 --> 00:02:03,456\nhello";let mut ts=[0u32;9];
        assert_eq!(omp_rust_srt_header(s.as_ptr(),s.len(),ts.as_mut_ptr()),1);assert_eq!(&ts[..8],&[0,1,2,345,0,2,3,456]);
    }}
}
