#include <TargetConditionals.h>
#if TARGET_OS_IOS
// Sona's face of the ported Clover renderer: the shader library and a Metal view that draws one.
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// The imported shaders. Player shaders only for now.
@interface CloverShaders : NSObject
/// Each entry: @"id", @"name", and @"problem" when the file is broken.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)playerShaders;
/// Checks a .metal file or Workshop JSON package with the renderer, then keeps it. Returns the
/// shader's name, or nil with `problem` set.
/// The built-in lyric shaders, same entries.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)lyricShaders;
+ (nullable NSString *)importFileAtURL:(NSURL *)url problem:(NSString *_Nullable *_Nonnull)problem;
+ (void)removeShaderWithIdentifier:(NSString *)identifier;
@end

/// Draws one shader on the GPU, full size, to sit behind or over the player.
@interface CloverShaderView : UIView
/// The shader's identifier, or nil to draw nothing and stop.
@property (nonatomic, copy, nullable) NSString *shaderIdentifier;
@property (nonatomic, strong, nullable) UIImage *artwork;
@property (nonatomic, strong, nullable) UIColor *accent;
@property (nonatomic, strong, nullable) UIColor *color0;
@property (nonatomic, strong, nullable) UIColor *color1;
@property (nonatomic, strong, nullable) UIColor *color2;
@property (nonatomic, copy, nullable) NSString *trackID;
@property (nonatomic) BOOL playing;
/// Fraction of full resolution the shader draws at, 0.35 to 1. The system scales it up. Default 0.6.
@property (nonatomic) CGFloat renderScale;
@property (nonatomic) double position;
@property (nonatomic) double duration;
/// Asked each frame for @[bass, mid, treble, beat], each 0 to 1. Nil draws silence.
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *(^levelProvider)(void);
/// Bass, mid and treble, 0 to 1, when the app has them.
/// Asked each frame for the sung line, for lyric shaders. Nil or empty draws no text.
@property (nonatomic, copy, nullable) NSString *(^lyricProvider)(void);
- (void)setBass:(float)bass mid:(float)mid treble:(float)treble;
@end

NS_ASSUME_NONNULL_END

#endif
