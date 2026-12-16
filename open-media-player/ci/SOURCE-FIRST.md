# Source-first build resources

Normal CI is screenshot-free. App assets, localization, licenses, build scripts and
synthetic fixture generator are tracked source files. Verified first-party generated
components and fixtures are archived under previews-local/build-reuse/ on the same
source branch. The fixture manifests bind every file to its generator SHA-256.
A cache miss regenerates the original H.264/macOS or MPEG-4/Windows test media once.

The CI compiler cache uses the existing Swift/Rust incremental build path. Its
inner keys include exact source and link inputs, compiler, SDK, target and flags.
The Actions cache is branch-scoped; restoring an older matching-toolchain entry
is only a seed. Build.sh validates its inner keys and hashes before exact reuse.
Never copy an old executable into a new build solely because its version matches.

Third-party archives must retain upstream rights and notices. The official pinned
VLCKit archive can be prepositioned in vendor/ (or supplied through
OMP_VLCKIT_VENDOR_DIR); its size and SHA-256 must match prepare-vlckit.sh.
Otherwise reuse the verified Actions or local archive. The existing distribution
review is incomplete: do not automatically commit proprietary SDKs, third-party
NuGet packages, runtime packs, or VLC archives into public source history.
Use native SDKs supplied by the runner and exact dependency caches instead.

DMG artifact first, verified platform Nightly after package/provenance and
home/playback tests, extended library tests afterward. Stable still requires
all functional gates and explicit approval. Superseded preview runs may be
cancelled; explicitly marked release runs use a separate concurrency group.
