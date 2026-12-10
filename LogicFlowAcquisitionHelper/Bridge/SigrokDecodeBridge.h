#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs libsigrokdecode protocol decoders on packed logic samples.
///
/// libsigrokdecode and glib are loaded with dlopen, like libsigrok (ADR 0003). The class
/// is not thread-safe: libsigrokdecode embeds one Python interpreter, so callers
/// serialize every call.
@interface SigrokDecodeBridge : NSObject

/// The loaded library, or nil when libsigrokdecode is unavailable.
@property (nonatomic, readonly, nullable) NSString *libraryPath;
/// Why the library or the decoders are unavailable, for diagnostics.
@property (nonatomic, readonly, nullable) NSString *unavailableReason;

- (instancetype)initWithFrameworksPath:(nullable NSString *)frameworksPath
                          decodersPath:(nullable NSString *)decodersPath
                            pythonHome:(nullable NSString *)pythonHome;

/// One dictionary per decoder that reads logic samples directly: id, name, longname,
/// desc, channels and optionalChannels (each [{id, name, desc}]), options
/// ([{id, desc, default, values}], values as NSString or NSNumber) and
/// annotationRows ([{id, desc}]).
- (NSArray<NSDictionary *> *)decoderCatalog;

/// Decodes `samples` and returns {annotations: [{start, end, row, rowDesc, texts}],
/// truncated}. Annotations of rows not in `visibleRows` are dropped; nil keeps all.
- (nullable NSDictionary *)decodeWithDecoderID:(NSString *)decoderID
                                      channels:(NSDictionary<NSString *, NSNumber *> *)channels
                                       options:(NSDictionary<NSString *, id> *)options
                                   visibleRows:(nullable NSArray<NSString *> *)visibleRows
                                  sampleRateHz:(unsigned long long)sampleRateHz
                                       samples:(NSData *)samples
                                      unitSize:(NSInteger)unitSize
                               annotationLimit:(NSInteger)annotationLimit
                                         error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
