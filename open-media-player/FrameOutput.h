#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
// Rust search core, linked only in the opt-in ARM64 build candidate.
extern int32_t omp_rust_hls_prefix(const uint8_t * _Nullable p, size_t n);
extern int32_t omp_rust_extinf_comma(const uint8_t * _Nullable p, size_t n);
extern int32_t omp_rust_media_extension(const uint8_t * _Nullable p, size_t n);
extern int32_t omp_rust_rank_batch(const uint8_t * _Nullable p, size_t n, const uint32_t * _Nullable ends, size_t count, const uint8_t * _Nullable q, size_t qn, int32_t * _Nullable out);
extern double omp_rust_similarity(const uint8_t * _Nullable a, size_t an, const uint8_t * _Nullable b, size_t bn, double minimum);
extern int32_t omp_rust_lrc_tags(const uint8_t * _Nullable p, size_t n, uint32_t * _Nullable out, size_t cap);
extern int32_t omp_rust_first_indices(const uint8_t * _Nullable p, size_t n, const uint32_t * _Nullable ends, size_t count, uint32_t * _Nullable out);
extern int32_t omp_rust_m3u_rows(const uint8_t * _Nullable p, size_t n, uint32_t * _Nullable out, size_t cap);
extern int32_t omp_rust_srt_header(const uint8_t * _Nullable p, size_t n, uint32_t * _Nullable out);
extern int32_t omp_rust_search_rank(const uint8_t * _Nullable hay, size_t hlen, const uint8_t * _Nullable needle, size_t nlen);
@interface OMPCastDiscovery : NSObject
- (BOOL)start;
- (void)stop;
- (NSArray<NSDictionary<NSString *,NSString *> *> *)devices;
- (BOOL)selectDevice:(NSString *)identifier NS_SWIFT_NAME(select(_:));
- (BOOL)applyToPlayer:(NSObject *)player NS_SWIFT_NAME(apply(to:));
- (BOOL)clearPlayer:(NSObject *)player NS_SWIFT_NAME(clear(_:));
- (void)clearSelection;
@end
@interface OMPPlaybackEndObserver : NSObject
- (BOOL)observePlayer:(NSObject *)player completion:(void (^)(void))completion NS_SWIFT_NAME(observe(_:completion:));
- (void)invalidate;
+ (double)durationForPlayer:(NSObject *)player NS_SWIFT_NAME(duration(_:));
@end
@interface OMPFrameView : NSView
@property(nonatomic, readonly) NSUInteger frameCount;
@property(nonatomic) BOOL preserveFrameAcrossSwitch;
- (nullable NSImage *)snapshotImage;
- (NSString *)callbackStats;
- (void)applySizing:(NSString *)mode player:(NSObject *)player width:(double)width height:(double)height native:(BOOL)native NS_SWIFT_NAME(applySizing(_:player:width:height:native:));
- (BOOL)attachPlayer:(NSObject *)player NS_SWIFT_NAME(attach(_:));
- (void)detachPlayer:(NSObject *)player NS_SWIFT_NAME(detach(_:));
@end
// Independent local-file decoder; callback runs on the main queue.
extern void OMPGenerateVideoThumbnail(NSURL *url, void (^completion)(CGImageRef _Nullable image, double duration));
NS_ASSUME_NONNULL_END
