#import "FrameOutput.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <string.h>
#import <math.h>

typedef void *(*FrameLock)(void *, void **);
typedef void (*FrameUnlock)(void *, void *, void *const *);
typedef void (*FrameDisplay)(void *, void *);
typedef unsigned (*FormatSetup)(void **, char *, unsigned *, unsigned *, unsigned *, unsigned *);
typedef void (*FormatCleanup)(void *);
typedef void (*SetCallbacks)(void *, FrameLock, FrameUnlock, FrameDisplay, void *);
typedef void (*SetFormatCallbacks)(void *, FormatSetup, FormatCleanup);
@interface OMPFrameView ()
@property(nonatomic, readwrite) NSUInteger frameCount;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL attached;
@property(nonatomic) BOOL pendingFrame;
@property(nonatomic) NSUInteger setups, received, stale, busy;
@property(nonatomic,strong) CALayer *videoLayer;
@property(nonatomic,strong) id latestFrame;
- (void)presentImage:(CGImageRef)image;
- (void)syncVideoLayer;
@end
@interface OMPFrameBuffer : NSObject
@property(nonatomic, strong) OMPFrameView *view;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) unsigned width, height, pitch;
@property(nonatomic) void *pixels;
@end
@implementation OMPFrameBuffer
- (void)dealloc { free(_pixels); }
@end
static void *PlayerPointer(NSObject *player) {
    SEL selector=NSSelectorFromString(@"libVLCMediaPlayer");
    if (![player respondsToSelector:selector]) return NULL;
    return ((void *(*)(id, SEL))[player methodForSelector:selector])(player, selector);
}
static void *VLCFunction(const char *name) {
    void *symbol=dlsym(RTLD_DEFAULT,name);
    if (symbol) return symbol;
    NSString *path=[NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"VLCKit.framework/Versions/A/VLCKit"];
    void *handle=dlopen(path.fileSystemRepresentation,RTLD_LAZY|RTLD_NOLOAD);
    if (!handle) return NULL;
    symbol=dlsym(handle,name);
    dlclose(handle);
    return symbol;
}
// A single independent libVLC decoder for thumbnails. Never mutate the
// user's playback media/player or attach a drawable to a visible window.
@interface OMPThumbJob : NSObject
@property(nonatomic,strong) dispatch_semaphore_t ready;
@property(nonatomic,strong) id image;
@end
@implementation OMPThumbJob
@end
typedef struct { void *job; unsigned width,height,pitch; void *pixels; } OMPThumbBuffer;
static unsigned ThumbSetup(void **opaque,char *chroma,unsigned *width,unsigned *height,unsigned *pitch,unsigned *lines){
    if(!*opaque || !*width || !*height)return 0;
    double scale=fmin(1.0,320.0/fmax(*width,*height));
    OMPThumbBuffer *b=calloc(1,sizeof(*b));if(!b)return 0;
    b->job=*opaque;b->width=MAX(1,(unsigned)(*width*scale));b->height=MAX(1,(unsigned)(*height*scale));
    b->pitch=(b->width*4+31)&~31u;
    if(posix_memalign(&b->pixels,32,(size_t)b->pitch*b->height)!=0){free(b);return 0;}
    memcpy(chroma,"RV32",4);*width=b->width;*height=b->height;*pitch=b->pitch;*lines=b->height;*opaque=b;return 1;
}
static void ThumbCleanup(void *opaque){OMPThumbBuffer *b=opaque;if(b){free(b->pixels);free(b);}}
static void *ThumbLock(void *opaque,void **planes){OMPThumbBuffer *b=opaque;*planes=b->pixels;return b->pixels;}
static void ThumbUnlock(void *opaque,void *picture,void *const *planes){
    @autoreleasepool{
        OMPThumbBuffer *b=opaque;
        OMPThumbJob *job=(__bridge OMPThumbJob *)b->job;
        @synchronized(job){
            if(job.image)return;
            CFDataRef data=CFDataCreate(kCFAllocatorDefault,b->pixels,(CFIndex)b->pitch*b->height);
            CGDataProviderRef provider=data?CGDataProviderCreateWithCFData(data):NULL;
            CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
            CGImageRef image=provider?CGImageCreate(b->width,b->height,8,32,b->pitch,space,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,NULL,false,kCGRenderingIntentDefault):NULL;
            if(image){job.image=(__bridge id)image;CGImageRelease(image);dispatch_semaphore_signal(job.ready);}
            if(space)CGColorSpaceRelease(space);if(provider)CGDataProviderRelease(provider);if(data)CFRelease(data);
        }
    }
}
void OMPGenerateVideoThumbnail(NSURL *url,void (^completion)(CGImageRef _Nullable,double)){
    static dispatch_queue_t queue;static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("omp.thumbnail.libvlc",dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_SERIAL,DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));});
    dispatch_async(queue,^{
        @autoreleasepool{
            void *(*newInstance)(int,const char *const *)=VLCFunction("libvlc_new");
            void (*releaseInstance)(void *)=VLCFunction("libvlc_release");
            void *(*newMedia)(void *,const char *)=VLCFunction("libvlc_media_new_path");
            void (*releaseMedia)(void *)=VLCFunction("libvlc_media_release");
            void (*option)(void *,const char *)=VLCFunction("libvlc_media_add_option");
            void *(*newPlayer)(void *)=VLCFunction("libvlc_media_player_new_from_media");
            void (*releasePlayer)(void *)=VLCFunction("libvlc_media_player_release");
            int (*play)(void *)=VLCFunction("libvlc_media_player_play");
            void (*stop)(void *)=VLCFunction("libvlc_media_player_stop");
            int64_t (*length)(void *)=VLCFunction("libvlc_media_player_get_length");
            SetCallbacks callbacks=(SetCallbacks)VLCFunction("libvlc_video_set_callbacks");
            SetFormatCallbacks formats=(SetFormatCallbacks)VLCFunction("libvlc_video_set_format_callbacks");
            OMPThumbJob *job=[OMPThumbJob new];job.ready=dispatch_semaphore_create(0);
            double seconds=0;
            if(url.isFileURL && newInstance && releaseInstance && newMedia && releaseMedia && option && newPlayer && releasePlayer && play && stop && callbacks && formats){
                const char *args[]={"--no-audio","--no-spu","--no-video-title-show","--avcodec-hw=none","--quiet"};
                void *instance=newInstance(5,args);
                if(instance){
                    void *media=newMedia(instance,url.fileSystemRepresentation);
                    if(media){
                        option(media,":no-audio");option(media,":no-spu");
                        void *player=newPlayer(media);
                        if(player){
                            callbacks(player,ThumbLock,ThumbUnlock,NULL,(__bridge void *)job);
                            formats(player,ThumbSetup,ThumbCleanup);
                            if(play(player)==0){
                                dispatch_semaphore_wait(job.ready,dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC));
                                if(length)seconds=fmax(0,(double)length(player)/1000.0);
                            }
                            // stop/release off main; the job survives until the
                            // decoder has stopped all callbacks and freed buffers.
                            stop(player);releasePlayer(player);
                        }
                        releaseMedia(media);
                    }
                    releaseInstance(instance);
                }
            }
            id image;@synchronized(job){image=job.image;}
            dispatch_async(dispatch_get_main_queue(),^{completion((__bridge CGImageRef)image,seconds);});
        }
    });
}
// Renderer discovery through the public VLCKit Objective-C API.
@protocol OMPRenderDiscoveryAPI <NSObject>
+ (NSArray *)list;
- (instancetype)initWithName:(NSString *)name;
- (BOOL)start;
- (void)stop;
- (NSArray *)renderers;
@end
@protocol OMPRenderDeviceAPI <NSObject>
@property(nonatomic,readonly) NSString *name;
@property(nonatomic,readonly) NSString *type;
@property(nonatomic,readonly) int flags;
@end
@protocol OMPRenderPlayerAPI <NSObject>
- (BOOL)setRendererItem:(id _Nullable)item;
@end
@interface OMPCastDiscovery ()
@property(nonatomic,strong) NSMutableArray *discoverers;
@property(nonatomic,strong) NSMutableDictionary *items;
@property(nonatomic,strong) id selected;
@end
@implementation OMPCastDiscovery
- (BOOL)start{
    if(self.discoverers.count)return YES;
    Class cls=NSClassFromString(@"VLCRendererDiscoverer");
    if(!cls || ![cls respondsToSelector:@selector(list)] ||
       ![NSClassFromString(@"VLCMediaPlayer") instancesRespondToSelector:@selector(setRendererItem:)])return NO;
    self.discoverers=[NSMutableArray array];
    for(id<OMPRenderDeviceAPI> desc in [(Class<OMPRenderDiscoveryAPI>)cls list]){
        id<OMPRenderDiscoveryAPI> d=[(id<OMPRenderDiscoveryAPI>)[cls alloc] initWithName:desc.name];
        if(d && [d start])[self.discoverers addObject:d];
    }
    return self.discoverers.count>0;
}
- (NSArray<NSDictionary<NSString *,NSString *> *> *)devices{
    NSMutableDictionary *fresh=[NSMutableDictionary dictionary];
    NSMutableArray *rows=[NSMutableArray array];
    for(id<OMPRenderDiscoveryAPI> d in self.discoverers){
        for(id<OMPRenderDeviceAPI> item in [[d renderers] copy]){
            if(![item.type isEqualToString:@"chromecast"])continue;
            NSString *key=[NSString stringWithFormat:@"%p",(__bridge void *)item];
            if(fresh[key])continue;
            fresh[key]=item;
            [rows addObject:@{@"id":key,@"name":item.name ?: @"Chromecast",@"flags":[NSString stringWithFormat:@"%d",item.flags]}];
        }
    }
    self.items=fresh;return rows;
}
- (BOOL)selectDevice:(NSString *)identifier{
    [self devices];id item=self.items[identifier];if(!item)return NO;
    self.selected=item;return YES;
}
- (BOOL)applyToPlayer:(NSObject *)player{
    return self.selected && [player respondsToSelector:@selector(setRendererItem:)] && [(id<OMPRenderPlayerAPI>)player setRendererItem:self.selected];
}
- (BOOL)clearPlayer:(NSObject *)player{
    return [player respondsToSelector:@selector(setRendererItem:)] && [(id<OMPRenderPlayerAPI>)player setRendererItem:nil];
}
- (void)clearSelection{self.selected=nil;}
- (void)stop{for(id<OMPRenderDiscoveryAPI> d in self.discoverers)[d stop];self.discoverers=nil;self.items=nil;}
- (void)dealloc{[self stop];}
@end
// libVLC 3 media-player events start at 0x100; EndReached is 0x109.
typedef void (*OMPVLCEventCallback)(const void *,void *);
typedef void *(*OMPEventManager)(void *);
typedef int (*OMPAttachEvent)(void *,int,OMPVLCEventCallback,void *);
typedef void (*OMPDetachEvent)(void *,int,OMPVLCEventCallback,void *);
@interface OMPPlaybackEndObserver ()
@property(nonatomic) void *manager;
@property(nonatomic,strong) NSObject *retainedPlayer;
@property(nonatomic,copy) void (^completion)(void);
@end
static void OMPPlaybackEnded(const void *event,void *opaque){
    @autoreleasepool{
        OMPPlaybackEndObserver *observer=(__bridge OMPPlaybackEndObserver *)opaque;
        void (^completion)(void)=observer.completion;
        if(completion)dispatch_async(dispatch_get_main_queue(),completion);
    }
}
@implementation OMPPlaybackEndObserver
- (BOOL)observePlayer:(NSObject *)player completion:(void (^)(void))completion{
    [self invalidate];
    void *mp=PlayerPointer(player);
    OMPEventManager managerFn=(OMPEventManager)VLCFunction("libvlc_media_player_event_manager");
    OMPAttachEvent attach=(OMPAttachEvent)VLCFunction("libvlc_event_attach");
    OMPDetachEvent detach=(OMPDetachEvent)VLCFunction("libvlc_event_detach");
    if(!mp || !managerFn || !attach || !detach)return NO;
    void *manager=managerFn(mp);
    if(!manager)return NO;
    self.retainedPlayer=player;self.completion=completion;
    if(attach(manager,0x109,OMPPlaybackEnded,(__bridge void *)self)!=0){
        self.completion=nil;self.retainedPlayer=nil;return NO;
    }
    self.manager=manager;return YES;
}
- (void)invalidate{
    if(self.manager){
        OMPDetachEvent detach=(OMPDetachEvent)VLCFunction("libvlc_event_detach");
        if(detach)detach(self.manager,0x109,OMPPlaybackEnded,(__bridge void *)self);
        self.manager=NULL;
    }
    self.completion=nil;self.retainedPlayer=nil;
}
- (void)dealloc{[self invalidate];}
+ (double)durationForPlayer:(NSObject *)player{
    void *mp=PlayerPointer(player);
    typedef int64_t (*GetLength)(void *);
    GetLength length=(GetLength)VLCFunction("libvlc_media_player_get_length");
    if(!mp || !length)return 0;
    return fmax(0,(double)length(mp)/1000.0);
}
@end
static unsigned Setup(void **opaque,char *chroma,unsigned *width,unsigned *height,unsigned *pitch,unsigned *lines) {
    @autoreleasepool {
        OMPFrameView *view=(__bridge OMPFrameView *)*opaque;
        if (!view || !*width || !*height) return 0;
        double scale=fmin(1.0,fmin(1920.0/(*width),1080.0/(*height)));
        unsigned w=MAX(1,(unsigned)(*width*scale)),h=MAX(1,(unsigned)(*height*scale));
        unsigned row=(w*4+31)&~31u;
        OMPFrameBuffer *buffer=[OMPFrameBuffer new];
        buffer.view=view; buffer.width=w; buffer.height=h; buffer.pitch=row;
        @synchronized(view) { buffer.generation=view.generation; view.setups++; }
        void *memory=NULL;
        if (posix_memalign(&memory,32,(size_t)row*h)!=0) return 0;
        buffer.pixels=memory;
        memcpy(chroma,"RV32",4);
        *width=w; *height=h; *pitch=row; *lines=h;
        *opaque=(__bridge_retained void *)buffer;
        return 1;
    }
}
static void Cleanup(void *opaque) {
    @autoreleasepool { if (opaque) { OMPFrameBuffer *buffer=(__bridge_transfer OMPFrameBuffer *)opaque; (void)buffer; } }
}
static void *Lock(void *opaque,void **planes) {
    OMPFrameBuffer *buffer=(__bridge OMPFrameBuffer *)opaque;
    *planes=buffer.pixels;
    return buffer.pixels;
}
static void Display(void *opaque,void *picture) {
    @autoreleasepool {
        OMPFrameBuffer *buffer=(__bridge OMPFrameBuffer *)opaque;
        OMPFrameView *view=buffer.view;
        NSUInteger generation=buffer.generation;
        @synchronized(view) {
            view.received++;
            if (!view.attached || view.generation!=generation) {view.stale++;return;}
            if (view.pendingFrame) {view.busy++;return;}
            view.pendingFrame=YES;
        }
        CFDataRef data=CFDataCreate(kCFAllocatorDefault,buffer.pixels,(CFIndex)buffer.pitch*buffer.height);
        CGDataProviderRef provider=data?CGDataProviderCreateWithCFData(data):NULL;
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        CGImageRef image=provider?CGImageCreate(buffer.width,buffer.height,8,32,buffer.pitch,space,
            kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,NULL,false,kCGRenderingIntentDefault):NULL;
        if (space) CGColorSpaceRelease(space);
        if (provider) CGDataProviderRelease(provider);
        if (data) CFRelease(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(view) {
                if (view.generation==generation) {
                    if (view.attached && image && view.window && !view.hidden && view.bounds.size.width>1 && view.bounds.size.height>1) {
                        [view presentImage:image];
                        if (view.videoLayer.superlayer == view.layer && view.videoLayer.contents) view.frameCount++;
                    }
                    view.pendingFrame=NO;
                }
            }
            if (image) CGImageRelease(image);
        });
    }
}
@implementation OMPFrameView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;
        self.layer.backgroundColor=NSColor.blackColor.CGColor;
        self.layer.masksToBounds=YES;
        self.videoLayer=[CALayer layer];
        self.videoLayer.contentsGravity=kCAGravityResizeAspect;
        self.videoLayer.masksToBounds=YES;
        [self syncVideoLayer];
    }
    return self;
}
// AppKit may redraw its backing layer during a SwiftUI update. Keep decoded
// images on a separately owned layer and retain the last frame across moves.
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer { [self syncVideoLayer]; }
- (void)layout { [super layout]; [self syncVideoLayer]; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self syncVideoLayer]; }
- (void)syncVideoLayer {
    if (!self.layer || !self.videoLayer) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (self.videoLayer.superlayer != self.layer) {
        [self.videoLayer removeFromSuperlayer];
        [self.layer addSublayer:self.videoLayer];
    }
    self.videoLayer.frame=self.layer.bounds;
    self.videoLayer.hidden=NO;
    self.videoLayer.opacity=1.0;
    self.videoLayer.contentsScale=self.window.backingScaleFactor ?: 1.0;
    if (self.videoLayer.contents != self.latestFrame) self.videoLayer.contents=self.latestFrame;
    [CATransaction commit];
}
- (void)presentImage:(CGImageRef)image {
    self.latestFrame=(__bridge id)image;
    [self syncVideoLayer];
}
- (NSString *)callbackStats {
    @synchronized(self) { return [NSString stringWithFormat:@"setup=%lu,received=%lu,stale=%lu,busy=%lu",(unsigned long)self.setups,(unsigned long)self.received,(unsigned long)self.stale,(unsigned long)self.busy]; }
}
- (NSImage *)snapshotImage {
    if (!self.latestFrame) return nil;
    return [[NSImage alloc] initWithCGImage:(__bridge CGImageRef)self.latestFrame size:NSZeroSize];
}
- (void)applySizing:(NSString *)mode player:(NSObject *)player width:(double)width height:(double)height native:(BOOL)native {
    BOOL fill=[mode isEqualToString:@"fill"],stretch=[mode isEqualToString:@"stretch"];
    BOOL original=[mode isEqualToString:@"original"];
    self.videoLayer.contentsGravity=original?kCAGravityCenter:fill?kCAGravityResizeAspectFill:stretch?kCAGravityResize:kCAGravityResizeAspect;
    [self syncVideoLayer];
    if(!native || width<1 || height<1)return;
    void *mp=PlayerPointer(player);if(!mp)return;
    typedef void (*SetGeometry)(void *,const char *);
    SetGeometry aspect=(SetGeometry)VLCFunction("libvlc_video_set_aspect_ratio");
    SetGeometry crop=(SetGeometry)VLCFunction("libvlc_video_set_crop_geometry");
    NSString *ratio=[NSString stringWithFormat:@"%d:%d",(int)round(width),(int)round(height)];
    if(aspect)aspect(mp,stretch?ratio.UTF8String:NULL);
    if(crop)crop(mp,fill?ratio.UTF8String:NULL);
    typedef void (*SetScale)(void *,float);
    SetScale scale=(SetScale)VLCFunction("libvlc_video_set_scale");
    if(scale)scale(mp,original?1.0f:0.0f);
}
- (BOOL)attachPlayer:(NSObject *)player {
    void *mp=PlayerPointer(player);
    SetCallbacks callbacks=(SetCallbacks)VLCFunction("libvlc_video_set_callbacks");
    SetFormatCallbacks formats=(SetFormatCallbacks)VLCFunction("libvlc_video_set_format_callbacks");
    if (!mp || !callbacks || !formats) {
        NSLog(@"OMP frame renderer unavailable: player=%d callbacks=%d format=%d",mp!=NULL,callbacks!=NULL,formats!=NULL);
        return NO;
    }
    @synchronized(self) { self.generation++;self.attached=YES;self.frameCount=0;self.pendingFrame=NO;self.setups=0;self.received=0;self.stale=0;self.busy=0; }
    if (!self.preserveFrameAcrossSwitch) { self.latestFrame=nil; self.videoLayer.contents=nil; }
    callbacks(mp,Lock,NULL,Display,(__bridge void *)self);
    formats(mp,Setup,Cleanup);
    NSLog(@"OMP VLC CPU frame renderer attached");
    return YES;
}
- (void)detachPlayer:(NSObject *)player {
    if (self.attached) {
        void *mp=PlayerPointer(player);
        SetCallbacks callbacks=(SetCallbacks)VLCFunction("libvlc_video_set_callbacks");
        SetFormatCallbacks formats=(SetFormatCallbacks)VLCFunction("libvlc_video_set_format_callbacks");
        @synchronized(self) { self.generation++;self.attached=NO;self.frameCount=0;self.pendingFrame=NO; }
        if (mp && callbacks && formats) { callbacks(mp,NULL,NULL,NULL,NULL);formats(mp,NULL,NULL); }
    }
    if (!self.preserveFrameAcrossSwitch) { self.latestFrame=nil; self.videoLayer.contents=nil; }
}
@end
