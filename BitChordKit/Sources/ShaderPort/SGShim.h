#include <TargetConditionals.h>
#if TARGET_OS_IOS
// Stand-ins for the tweak's Core helpers (SGLog, SGFlag, SGString, SGPrefsChanged), which the
// ported renderer and library call. Here they are plain NSUserDefaults and os_log.
#import <Foundation/Foundation.h>
#import <os/log.h>

#define SGLog(fmt, ...) os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[shaderport] %{public}s", [NSString stringWithFormat:(fmt), ##__VA_ARGS__].UTF8String)

static inline BOOL SGFlag(NSString *key, BOOL fallback) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value boolValue] : fallback;
}
static inline NSString *SGString(NSString *key) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}
static inline void SGPrefsChanged(void) {}

#endif
