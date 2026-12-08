#import <Foundation/Foundation.h>

/// Locating, downloading and verifying yt-dlp and ffmpeg.
@interface OPTools : NSObject

/// ~/Library/Application Support/Opium/bin (where Opium installs its own copies)
+ (NSString *)managedDir;
+ (NSString *)findYtDlp;     // nil if not found
+ (NSString *)findFfmpeg;    // nil if not found
+ (NSString *)searchPath;    // PATH value handed to child processes
+ (NSString *)defaultOutputDir;

/// Installs whatever is missing. With force == YES, yt-dlp is re-downloaded even if present (update).
/// Callbacks arrive on the main queue. fraction < 0 means "unknown".
+ (void)installForce:(BOOL)force
            progress:(void (^)(NSString *label, double fraction))progress
          completion:(void (^)(NSString *errorOrNil))completion;

@end
