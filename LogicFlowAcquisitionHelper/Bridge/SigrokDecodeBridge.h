#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs libsigrokdecode protocol decoders on packed logic samples.
///
/// libsigrokdecode and glib are loaded with dlopen, like libsigrok (ADR 0003). The class
/// is not thread-safe: libsigrokdecode embeds one Python interpreter, so callers
/// serialize every call.
/// One libsigrokdecode session kept open across parts of a capture. Owned by the caller;
/// the session and its decoders are freed when the stream is released. Use it from one
/// thread at a time, like the bridge.
@interface LFDDecodeStream : NSObject
/// True once the stream stopped keeping annotations at its limit.
@property (nonatomic, readonly) BOOL truncated;
/// Decodes the next samples, numbered on from the previous part, and returns the
/// annotations they completed ([{decoder, start, end, row, rowDesc, class, texts}]).
- (nullable NSArray<NSDictionary *> *)feedSamples:(NSData *)samples error:(NSError * _Nullable * _Nullable)error;
@end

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

/// Opens a decode that is fed in parts, for decoding while capturing. Parameters as for
/// -decodeWithDecoderID:…; `annotationLimit` covers the whole stream.
- (nullable LFDDecodeStream *)openStreamWithDecoderID:(NSString *)decoderID
                                             channels:(NSDictionary<NSString *, NSNumber *> *)channels
                                              options:(NSDictionary<NSString *, id> *)options
                                          visibleRows:(nullable NSArray<NSString *> *)visibleRows
                                                stack:(nullable NSArray<NSDictionary *> *)stack
                                         sampleRateHz:(unsigned long long)sampleRateHz
                                             unitSize:(NSInteger)unitSize
                                      annotationLimit:(NSInteger)annotationLimit
                                                error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
