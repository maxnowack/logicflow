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

/// One dictionary per decoder that reads logic samples or another decoder's output: id,
/// name, longname, desc, channels and optionalChannels (each [{id, name, desc}]), options
/// ([{id, desc, default, values}], values as NSString or NSNumber), annotationRows
/// ([{id, desc}]), inputs and outputs (["logic"], ["i2c"], …).
- (NSArray<NSDictionary *> *)decoderCatalog;

/// Decodes `samples` and returns {annotations: [{decoder, start, end, row, rowDesc, class,
/// texts}], truncated}. `stack` lists decoders ([{id, options}]) stacked in order on top of
/// this one, each reading the output of the one below. Annotations of this decoder's rows
/// not in `visibleRows` are dropped; nil keeps all; stacked decoders keep every row.
- (nullable NSDictionary *)decodeWithDecoderID:(NSString *)decoderID
                                      channels:(NSDictionary<NSString *, NSNumber *> *)channels
                                       options:(NSDictionary<NSString *, id> *)options
                                   visibleRows:(nullable NSArray<NSString *> *)visibleRows
                                         stack:(nullable NSArray<NSDictionary *> *)stack
                                  sampleRateHz:(unsigned long long)sampleRateHz
                                       samples:(NSData *)samples
                                      unitSize:(NSInteger)unitSize
                               annotationLimit:(NSInteger)annotationLimit
                                         error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
