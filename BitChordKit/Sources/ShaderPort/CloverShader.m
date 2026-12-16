#include <TargetConditionals.h>
#if TARGET_OS_IOS
#import "CloverShader.h"
#import "SGShaderPort.h"
#import "SGPortRenderer.h"
#import "SGShim.h"
#import <QuartzCore/CAMetalLayer.h>

@implementation CloverShaders

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)playerShaders {
    NSMutableArray *out = [NSMutableArray array];
    for (SGPortShader *shader in SGShaderPortLibrary()) {
        if (shader.spot != SGShaderPortSpotPlayer) continue;
        NSMutableDictionary *entry = [@{@"id": shader.identifier ?: @"", @"name": shader.name ?: @""} mutableCopy];
        if (shader.problem) entry[@"problem"] = shader.problem;
        [out addObject:entry];
    }
    return out;
}

+ (NSString *)importFileAtURL:(NSURL *)url problem:(NSString **)problem {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        NSNumber *size = nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        if (!size.unsignedLongLongValue || size.unsignedLongLongValue > 8 * 1024 * 1024) {
            *problem = @"Choose a readable, non-empty file up to 8 MB."; return nil;
        }
        NSString *ext = url.pathExtension.lowercaseString;
        if (![ext isEqual:@"json"] && ![ext isEqual:@"metal"]) {
            *problem = @"Choose a Workshop JSON package or a .metal shader."; return nil;
        }
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
        if (!data) { *problem = error.localizedDescription; return nil; }
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *stage = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        [manager createDirectoryAtURL:stage withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *staged = [stage URLByAppendingPathComponent:url.lastPathComponent];
        [data writeToURL:staged options:NSDataWritingAtomic error:nil];
        @try {
            SGPortShader *shader = SGShaderPortRead(staged, SGShaderPortSpotPlayer);
            if (!shader || shader.problem) {
                *problem = shader.problem ?: @"A manifest alone cannot run. Choose a Workshop JSON that contains generated Metal."; return nil;
            }
            SGPortRenderer *renderer = [[SGPortRenderer alloc] initWithShader:shader];
            if (!renderer || renderer.problem) { *problem = renderer.problem ?: @"Metal is unavailable."; return nil; }
            NSMutableString *safe = [NSMutableString string];
            for (NSUInteger i = 0; i < shader.identifier.length && safe.length < 60; i++) {
                unichar c = [shader.identifier characterAtIndex:i];
                [safe appendFormat:@"%C", (unichar)([NSCharacterSet.alphanumericCharacterSet characterIsMember:c] ? c : '-')];
            }
            NSURL *dir = [NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES];
            NSURL *dest = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", safe.length ? safe : @"shader", ext]];
            if (![data writeToURL:dest options:NSDataWritingAtomic error:&error]) { *problem = error.localizedDescription; return nil; }
            SGShaderPortReloadLibrary();
            return shader.name;
        } @finally {
            [manager removeItemAtURL:stage error:nil];
        }
    } @finally {
        if (scoped) [url stopAccessingSecurityScopedResource];
    }
}

+ (void)removeShaderWithIdentifier:(NSString *)identifier {
    NSURL *dir = [NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES];
    for (NSURL *item in [NSFileManager.defaultManager contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:nil]) {
        NSString *ext = item.pathExtension.lowercaseString;
        if (![ext isEqual:@"json"] && ![ext isEqual:@"metal"]) continue;
        SGPortShader *shader = SGShaderPortRead(item, SGShaderPortSpotPlayer);
        if ([shader.identifier isEqual:identifier]) [NSFileManager.defaultManager removeItemAtURL:item error:nil];
    }
    SGShaderPortReloadLibrary();
}

@end

@implementation CloverShaderView {
    SGPortRenderer *_renderer;
    CADisplayLink *_link;
    CFTimeInterval _start, _last;
    NSString *_loaded;
    SGShaderPortFeed *_feed;
    float _bass, _mid, _treble, _beat;
    BOOL _feedDirty;
}

+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        CAMetalLayer *metal = (CAMetalLayer *)self.layer;
        metal.device = MTLCreateSystemDefaultDevice();
        metal.pixelFormat = MTLPixelFormatBGRA8Unorm;
        metal.framebufferOnly = YES;
        metal.opaque = NO;
        _feed = [SGShaderPortFeed new];
        _feedDirty = YES;
    }
    return self;
}

- (void)dealloc { [_link invalidate]; }

- (void)setShaderIdentifier:(NSString *)identifier {
    if ([_shaderIdentifier isEqual:identifier]) return;
    _shaderIdentifier = [identifier copy];
    [self reload];
}

- (void)reload {
    _renderer = nil;
    _loaded = nil;
    SGPortShader *found = nil;
    for (SGPortShader *shader in SGShaderPortLibrary())
        if (shader.spot == SGShaderPortSpotPlayer && !shader.problem && [shader.identifier isEqual:_shaderIdentifier]) { found = shader; break; }
    if (found) {
        _renderer = [[SGPortRenderer alloc] initWithShader:found];
        if (_renderer.problem) _renderer = nil;
        _feedDirty = YES;
    }
    [self updateLink];
}

- (void)updateLink {
    BOOL run = _renderer && self.window && !self.hidden;
    if (run && !_link) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        _link.preferredFramesPerSecond = 60;
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        _start = 0; _last = 0;
    } else if (!run && _link) {
        [_link invalidate];
        _link = nil;
    }
}

- (void)didMoveToWindow { [super didMoveToWindow]; [self updateLink]; }

- (void)setArtwork:(UIImage *)artwork { _artwork = artwork; _feed.artwork = artwork; _feedDirty = YES; }
- (void)setAccent:(UIColor *)color { _accent = color; _feed.accent = color; _feedDirty = YES; }
- (void)setColor0:(UIColor *)color { _color0 = color; _feed.color0 = color; _feedDirty = YES; }
- (void)setColor1:(UIColor *)color { _color1 = color; _feed.color1 = color; _feedDirty = YES; }
- (void)setColor2:(UIColor *)color { _color2 = color; _feed.color2 = color; _feedDirty = YES; }
- (void)setTrackID:(NSString *)trackID { _trackID = [trackID copy]; _feed.trackURI = trackID; _feedDirty = YES; }
- (void)setBass:(float)bass mid:(float)mid treble:(float)treble { _bass = bass; _mid = mid; _treble = treble; }

- (void)tick:(CADisplayLink *)link {
    CAMetalLayer *metal = (CAMetalLayer *)self.layer;
    CGFloat scale = self.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGSize pixels = CGSizeMake(MAX(1, floor(self.bounds.size.width * scale)), MAX(1, floor(self.bounds.size.height * scale)));
    if (pixels.width < 2 || pixels.height < 2 || !_renderer) return;
    if (!CGSizeEqualToSize(metal.drawableSize, pixels)) { metal.drawableSize = pixels; metal.contentsScale = scale; }
    if (_feedDirty) { [_renderer takeFeed:_feed]; _feedDirty = NO; }
    CFTimeInterval now = link.timestamp;
    if (!_start) _start = now;
    float delta = _last ? (float)(now - _last) : 0;
    _last = now;
    if (self.levelProvider && _playing) {
        NSArray<NSNumber *> *levels = self.levelProvider();
        if (levels.count >= 4) {
            _bass = levels[0].floatValue; _mid = levels[1].floatValue;
            _treble = levels[2].floatValue; _beat = levels[3].floatValue;
        }
    } else if (!_playing) {
        _bass = _mid = _treble = _beat = 0;
    }
    id<CAMetalDrawable> drawable = [metal nextDrawable];
    if (!drawable) return;
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    SGPortFrame frame = {
        .size = self.bounds.size, .scale = scale, .time = reduce ? 0 : (float)(now - _start), .delta = reduce ? 0 : delta,
        .position = (float)_position, .duration = (float)_duration, .rate = 1,
        .playing = _playing, .reduceMotion = reduce, .focusLine = -1,
        .bass = _bass, .mid = _mid, .treble = _treble, .beat = _beat,
        .trackSeed = (_trackID.hash & 0xffffff) / 16777216.f,
    };
    id<MTLCommandBuffer> command = [_renderer draw:frame into:drawable.texture opaque:NO];
    if (!command) return;
    [command presentDrawable:drawable];
    [command commit];
}

@end

#endif
