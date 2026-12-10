#import "SigrokBridge.h"

#include <dlfcn.h>
#include <string.h>

typedef struct _GSList {
    void *data;
    struct _GSList *next;
} GSList;

typedef struct _GVariant GVariant;
typedef int gboolean;

struct sr_context;
struct sr_session;
struct sr_dev_inst;
struct sr_channel;
struct sr_dev_driver {
    const char *name;
    const char *longname;
    int api_version;
};

struct sr_datafeed_packet {
    uint16_t type;
    const void *payload;
};

struct sr_datafeed_logic {
    uint64_t length;
    uint16_t unitsize;
    void *data;
};

typedef int (*sr_init_fn)(struct sr_context **ctx);
typedef int (*sr_exit_fn)(struct sr_context *ctx);
typedef struct sr_dev_driver **(*sr_driver_list_fn)(const struct sr_context *ctx);
typedef int (*sr_driver_init_fn)(struct sr_context *ctx, struct sr_dev_driver *driver);
typedef GSList *(*sr_driver_scan_fn)(struct sr_dev_driver *driver, GSList *options);
typedef int (*sr_dev_clear_fn)(const struct sr_dev_driver *driver);
typedef int (*sr_dev_open_fn)(struct sr_dev_inst *sdi);
typedef int (*sr_dev_close_fn)(struct sr_dev_inst *sdi);
typedef struct sr_dev_driver *(*sr_dev_inst_driver_get_fn)(const struct sr_dev_inst *sdi);
typedef const char *(*sr_dev_inst_string_get_fn)(const struct sr_dev_inst *sdi);
typedef GSList *(*sr_dev_inst_channels_get_fn)(const struct sr_dev_inst *sdi);
typedef int (*sr_dev_channel_enable_fn)(struct sr_channel *channel, gboolean state);
typedef int (*sr_config_set_fn)(const struct sr_dev_inst *sdi, const void *cg, uint32_t key, GVariant *data);
typedef int (*sr_config_commit_fn)(const struct sr_dev_inst *sdi);
typedef int (*sr_session_new_fn)(struct sr_context *ctx, struct sr_session **session);
typedef int (*sr_session_destroy_fn)(struct sr_session *session);
typedef int (*sr_session_dev_add_fn)(struct sr_session *session, struct sr_dev_inst *sdi);
typedef int (*sr_session_datafeed_callback_add_fn)(struct sr_session *session, void (*cb)(const struct sr_dev_inst *, const struct sr_datafeed_packet *, void *), void *cb_data);
typedef int (*sr_session_start_fn)(struct sr_session *session);
typedef int (*sr_session_run_fn)(struct sr_session *session);
typedef int (*sr_session_stop_fn)(struct sr_session *session);
typedef int (*sr_log_loglevel_set_fn)(int loglevel);
typedef void (*g_slist_free_fn)(GSList *list);
typedef GVariant *(*g_variant_new_uint64_fn)(uint64_t value);
typedef void (*g_variant_unref_fn)(GVariant *value);
struct sr_trigger;
struct sr_trigger_stage;
typedef struct sr_trigger *(*sr_trigger_new_fn)(const char *name);
typedef void (*sr_trigger_free_fn)(struct sr_trigger *trig);
typedef struct sr_trigger_stage *(*sr_trigger_stage_add_fn)(struct sr_trigger *trig);
typedef int (*sr_trigger_match_add_fn)(struct sr_trigger_stage *stage, struct sr_channel *ch, int trigger_match, float value);
typedef int (*sr_session_trigger_set_fn)(struct sr_session *session, struct sr_trigger *trig);

static constexpr int SR_OK = 0;
static constexpr int SR_LOG_INFO = 3;
static constexpr uint16_t SR_DF_HEADER = 10000;
static constexpr uint16_t SR_DF_END = 10001;
static constexpr uint16_t SR_DF_TRIGGER = 10003;
static constexpr uint16_t SR_DF_LOGIC = 10004;
static constexpr uint32_t SR_CONF_SAMPLERATE = 30000;
static constexpr uint32_t SR_CONF_CAPTURE_RATIO = 30001;
static constexpr int SR_TRIGGER_RISING = 3;
static constexpr int SR_TRIGGER_FALLING = 4;
/// Share of the capture recorded before the trigger fires, in percent.
static constexpr uint64_t LFH_PRE_TRIGGER_PERCENT = 10;
static constexpr uint32_t SR_CONF_LIMIT_MSEC = 50000;
static constexpr uint32_t SR_CONF_LIMIT_SAMPLES = 50001;

@class SigrokBridge;

@interface LFHSigrokCaptureState : NSObject
@property (nonatomic, weak) SigrokBridge *bridge;
@property (nonatomic, copy) NSString *captureID;
@property (nonatomic, assign) struct sr_session *session;
@property (nonatomic, assign) struct sr_dev_inst *device;
@property (nonatomic, assign) struct sr_trigger *trigger;
@property (nonatomic, assign) uint64_t sampleRateHz;
@property (nonatomic, assign) NSInteger channelCount;
@property (nonatomic, assign) NSUInteger expectedSamples;
@property (nonatomic, assign) NSUInteger emittedSamples;
@property (nonatomic, assign) BOOL terminal;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *pendingEvents;
@property (nonatomic, strong, nullable) NSDictionary *terminalError;
@end

@implementation LFHSigrokCaptureState
@end

static void LFHSigrokDatafeedCallback(const struct sr_dev_inst *sdi, const struct sr_datafeed_packet *packet, void *cb_data);

@implementation SigrokBridge {
    void *_sigrokHandle;
    void *_sigrokDecodeHandle;
    void *_glibHandle;
    NSString *_sigrokPath;
    NSString *_sigrokDecodePath;
    NSString *_glibPath;
    struct sr_context *_context;
    NSMutableSet<NSString *> *_initializedDrivers;
    NSMutableDictionary<NSString *, NSValue *> *_devicePointers;
    NSMutableDictionary<NSString *, NSDictionary *> *_deviceMetadata;
    NSMutableDictionary<NSString *, LFHSigrokCaptureState *> *_captureStates;
}

+ (BOOL)isLikelyFX2AnalyzerWithDriverName:(NSString *)driverName
                           driverLongName:(NSString *)driverLongName
                                   vendor:(NSString *)vendor
                                    model:(NSString *)model {
    NSString *haystack = [@[driverName, driverLongName, vendor, model] componentsJoinedByString:@" "].lowercaseString;
    NSArray<NSString *> *keywords = @[@"fx2", @"fx2lafw", @"logic", @"analyzer", @"saleae", @"weact", @"cy7c68013"];
    for (NSString *keyword in keywords) {
        if ([haystack containsString:keyword]) {
            return YES;
        }
    }
    return NO;
}

+ (NSDictionary *)userInfoForSigrokFailureWithCode:(NSInteger)code
                                       description:(NSString *)description
                                        diagnostics:(NSString *)diagnostics {
    return @{NSLocalizedDescriptionKey: description, @"diagnostics": diagnostics, @"sigrokCode": @(code)};
}

+ (NSString *)stringFromCString:(const char *)value {
    if (value == NULL || value[0] == '\0') {
        return nil;
    }

    return [NSString stringWithUTF8String:value];
}

+ (NSUInteger)countList:(GSList *)list {
    NSUInteger count = 0;
    for (GSList *node = list; node != NULL; node = node->next) {
        count += 1;
    }
    return count;
}

+ (NSString *)deviceIdentifierWithDriverName:(NSString *)driverName
                                  connection:(NSString *)connection
                                      serial:(NSString *)serial
                                      vendor:(NSString *)vendor
                                       model:(NSString *)model {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (driverName.length > 0) {
        [parts addObject:driverName];
    }
    if (connection.length > 0) {
        [parts addObject:connection];
    } else if (serial.length > 0) {
        [parts addObject:serial];
    } else {
        if (vendor.length > 0) {
            [parts addObject:vendor];
        }
        if (model.length > 0) {
            [parts addObject:model];
        }
    }

    return parts.count > 0 ? [parts componentsJoinedByString:@":"] : [[NSUUID UUID] UUIDString];
}

+ (NSString *)displayNameWithVendor:(NSString *)vendor
                               model:(NSString *)model
                          driverName:(NSString *)driverName
                      driverLongName:(NSString *)driverLongName {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (vendor.length > 0) {
        [parts addObject:vendor];
    }
    if (model.length > 0) {
        [parts addObject:model];
    }
    if (parts.count > 0) {
        return [parts componentsJoinedByString:@" "];
    }
    if (driverLongName.length > 0) {
        return driverLongName;
    }
    if (driverName.length > 0) {
        return driverName.uppercaseString;
    }
    return @"Sigrok Device";
}

+ (void *)openLibraryFromCandidates:(NSArray<NSString *> *)candidates resolvedPath:(NSString * _Nullable __autoreleasing *)resolvedPath {
    for (NSString *candidate in candidates) {
        void *handle = dlopen(candidate.fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL);
        if (handle != NULL) {
            if (resolvedPath != NULL) {
                *resolvedPath = candidate;
            }
            return handle;
        }
    }

    return NULL;
}

+ (NSDictionary *)headerEventWithChannelCount:(NSInteger)channelCount sampleRateHz:(uint64_t)sampleRateHz {
    return @{
        @"kind": @"header",
        @"channelCount": @(channelCount),
        @"sampleRateHz": @(sampleRateHz)
    };
}

+ (NSDictionary *)progressEventWithValue:(double)progress {
    return @{
        @"kind": @"progress",
        @"progress": @(MAX(0.0, MIN(progress, 1.0)))
    };
}

+ (NSDictionary *)triggerEventWithSampleIndex:(NSUInteger)sampleIndex {
    return @{
        @"kind": @"triggerObserved",
        @"sampleIndex": @(sampleIndex)
    };
}

+ (NSDictionary *)captureEndedEvent {
    return @{ @"kind": @"captureEnded" };
}

+ (NSDictionary *)logicChunkEventWithStartSampleIndex:(NSUInteger)startSampleIndex
                                           sampleRate:(uint64_t)sampleRateHz
                                          channelCount:(NSInteger)channelCount
                                             unitSize:(NSUInteger)unitSize
                                              samples:(NSArray<NSNumber *> *)samples {
    return @{
        @"kind": @"logicChunk",
        @"chunk": @{
            @"startSampleIndex": @(startSampleIndex),
            @"sampleCount": @(samples.count),
            @"unitSize": @(unitSize),
            @"channelCount": @(channelCount),
            @"sampleRateHz": @(sampleRateHz),
            @"samples": samples
        }
    };
}

+ (NSDictionary *)errorDictionaryWithTitle:(NSString *)title body:(NSString *)body diagnostics:(NSString *)diagnostics {
    return @{
        @"id": [[NSUUID UUID] UUIDString],
        @"title": title,
        @"body": body,
        @"primaryAction": @"Retry",
        @"secondaryAction": @"Show Details",
        @"diagnostics": diagnostics
    };
}

- (instancetype)init {
    self = [super init];
    if (!self) {
        return nil;
    }

    _initializedDrivers = [NSMutableSet set];
    _devicePointers = [NSMutableDictionary dictionary];
    _deviceMetadata = [NSMutableDictionary dictionary];
    _captureStates = [NSMutableDictionary dictionary];

    NSString *sigrokPath = nil;
    NSString *sigrokDecodePath = nil;
    NSString *glibPath = nil;
    NSString *frameworksPath = [NSBundle mainBundle].privateFrameworksPath;
    _sigrokHandle = [SigrokBridge openLibraryFromCandidates:@[
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libsigrok.4.dylib"] : @"",
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libsigrok.dylib"] : @"",
        @"libsigrok.dylib",
        @"/opt/homebrew/lib/libsigrok.dylib",
        @"/opt/homebrew/opt/libsigrok/lib/libsigrok.dylib",
        @"/usr/local/lib/libsigrok.dylib"
    ] resolvedPath:&sigrokPath];
    _sigrokDecodeHandle = [SigrokBridge openLibraryFromCandidates:@[
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libsigrokdecode.4.dylib"] : @"",
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libsigrokdecode.dylib"] : @"",
        @"libsigrokdecode.dylib",
        @"/opt/homebrew/lib/libsigrokdecode.dylib",
        @"/opt/homebrew/opt/libsigrokdecode/lib/libsigrokdecode.dylib",
        @"/usr/local/lib/libsigrokdecode.dylib"
    ] resolvedPath:&sigrokDecodePath];
    _glibHandle = [SigrokBridge openLibraryFromCandidates:@[
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libglib-2.0.0.dylib"] : @"",
        frameworksPath != nil ? [frameworksPath stringByAppendingPathComponent:@"libglib-2.0.dylib"] : @"",
        @"libglib-2.0.dylib",
        @"/opt/homebrew/lib/libglib-2.0.dylib",
        @"/opt/homebrew/opt/glib/lib/libglib-2.0.dylib",
        @"/usr/local/lib/libglib-2.0.dylib"
    ] resolvedPath:&glibPath];
    _sigrokPath = [sigrokPath copy];
    _sigrokDecodePath = [sigrokDecodePath copy];
    _glibPath = [glibPath copy];

    sr_init_fn sr_init_ptr = (sr_init_fn)[self sigrokSymbol:"sr_init"];
    sr_log_loglevel_set_fn sr_log_loglevel_set_ptr = (sr_log_loglevel_set_fn)[self sigrokSymbol:"sr_log_loglevel_set"];
    if (sr_log_loglevel_set_ptr != NULL) {
        sr_log_loglevel_set_ptr(SR_LOG_INFO);
    }
    // The fx2lafw firmware ships in the helper; libsigrok otherwise searches only the
    // Homebrew prefix it was built for. An existing variable wins, for development.
    NSString *bundledFirmware = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"sigrok-firmware"];
    if ([NSFileManager.defaultManager fileExistsAtPath:bundledFirmware]) {
        setenv("SIGROK_FIRMWARE_DIR", bundledFirmware.fileSystemRepresentation, 0);
    }
    if (sr_init_ptr != NULL) {
        sr_init_ptr(&_context);
    }

    return self;
}

- (void)dealloc {
    [self cancelAllCaptures];

    sr_exit_fn sr_exit_ptr = (sr_exit_fn)[self sigrokSymbol:"sr_exit"];
    if (sr_exit_ptr != NULL && _context != NULL) {
        sr_exit_ptr(_context);
        _context = NULL;
    }

    if (_sigrokHandle != NULL) {
        dlclose(_sigrokHandle);
    }
    if (_sigrokDecodeHandle != NULL) {
        dlclose(_sigrokDecodeHandle);
    }
    if (_glibHandle != NULL) {
        dlclose(_glibHandle);
    }
}

- (void *)sigrokSymbol:(const char *)name {
    return _sigrokHandle != NULL ? dlsym(_sigrokHandle, name) : NULL;
}

- (void *)glibSymbol:(const char *)name {
    return _glibHandle != NULL ? dlsym(_glibHandle, name) : NULL;
}

- (BOOL)sigrokAvailable {
    return _sigrokHandle != NULL && _context != NULL;
}

- (BOOL)sigrokdecodeAvailable {
    return _sigrokDecodeHandle != NULL;
}

- (NSString *)backendDescription {
    if (self.sigrokAvailable && self.sigrokdecodeAvailable) {
        return [NSString stringWithFormat:@"XPC helper with dynamic sigrok bridge (%@, %@)", self.sigrokPath, self.sigrokdecodePath];
    }

    if (self.sigrokAvailable) {
        return [NSString stringWithFormat:@"XPC helper with dynamic sigrok bridge (%@, sigrokdecode unavailable)", self.sigrokPath];
    }

    return @"XPC helper active, sigrok libraries not found locally";
}

- (NSString *)sigrokPath {
    return _sigrokPath;
}

- (NSString *)sigrokdecodePath {
    return _sigrokDecodePath;
}

- (NSArray<NSDictionary *> *)scanDevices {
    @synchronized (self) {
        if (_context == NULL) {
            return @[];
        }

        if (_captureStates.count > 0 && _deviceMetadata.count > 0) {
            return _deviceMetadata.allValues;
        }

        sr_driver_list_fn sr_driver_list_ptr = (sr_driver_list_fn)[self sigrokSymbol:"sr_driver_list"];
        sr_driver_init_fn sr_driver_init_ptr = (sr_driver_init_fn)[self sigrokSymbol:"sr_driver_init"];
        sr_driver_scan_fn sr_driver_scan_ptr = (sr_driver_scan_fn)[self sigrokSymbol:"sr_driver_scan"];
        sr_dev_clear_fn sr_dev_clear_ptr = (sr_dev_clear_fn)[self sigrokSymbol:"sr_dev_clear"];
        sr_dev_inst_driver_get_fn sr_dev_inst_driver_get_ptr = (sr_dev_inst_driver_get_fn)[self sigrokSymbol:"sr_dev_inst_driver_get"];
        sr_dev_inst_string_get_fn sr_dev_inst_vendor_get_ptr = (sr_dev_inst_string_get_fn)[self sigrokSymbol:"sr_dev_inst_vendor_get"];
        sr_dev_inst_string_get_fn sr_dev_inst_model_get_ptr = (sr_dev_inst_string_get_fn)[self sigrokSymbol:"sr_dev_inst_model_get"];
        sr_dev_inst_string_get_fn sr_dev_inst_sernum_get_ptr = (sr_dev_inst_string_get_fn)[self sigrokSymbol:"sr_dev_inst_sernum_get"];
        sr_dev_inst_string_get_fn sr_dev_inst_connid_get_ptr = (sr_dev_inst_string_get_fn)[self sigrokSymbol:"sr_dev_inst_connid_get"];
        sr_dev_inst_channels_get_fn sr_dev_inst_channels_get_ptr = (sr_dev_inst_channels_get_fn)[self sigrokSymbol:"sr_dev_inst_channels_get"];
        g_slist_free_fn g_slist_free_ptr = (g_slist_free_fn)[self glibSymbol:"g_slist_free"];

        if (sr_driver_list_ptr == NULL || sr_driver_init_ptr == NULL || sr_driver_scan_ptr == NULL || sr_dev_inst_vendor_get_ptr == NULL || sr_dev_inst_model_get_ptr == NULL || sr_dev_inst_channels_get_ptr == NULL) {
            return @[];
        }

        NSMutableDictionary<NSString *, NSValue *> *newPointers = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSDictionary *> *newMetadata = [NSMutableDictionary dictionary];
        struct sr_dev_driver **driverList = sr_driver_list_ptr(_context);
        if (driverList == NULL) {
            return @[];
        }

        for (struct sr_dev_driver **driverEntry = driverList; *driverEntry != NULL; driverEntry++) {
            struct sr_dev_driver *driver = *driverEntry;
            NSString *driverName = [SigrokBridge stringFromCString:driver->name] ?: @"";
            if (driverName.length == 0) {
                continue;
            }

            if (![_initializedDrivers containsObject:driverName]) {
                if (sr_driver_init_ptr(_context, driver) == SR_OK) {
                    [_initializedDrivers addObject:driverName];
                } else {
                    continue;
                }
            }

            if (sr_dev_clear_ptr != NULL) {
                sr_dev_clear_ptr(driver);
            }

            GSList *scanned = sr_driver_scan_ptr(driver, NULL);
            for (GSList *node = scanned; node != NULL; node = node->next) {
                struct sr_dev_inst *device = (struct sr_dev_inst *)node->data;
                struct sr_dev_driver *deviceDriver = sr_dev_inst_driver_get_ptr != NULL ? sr_dev_inst_driver_get_ptr(device) : driver;
                NSString *driverLongName = [SigrokBridge stringFromCString:deviceDriver != NULL ? deviceDriver->longname : NULL] ?: @"";
                NSString *vendor = [SigrokBridge stringFromCString:sr_dev_inst_vendor_get_ptr(device)] ?: @"";
                NSString *model = [SigrokBridge stringFromCString:sr_dev_inst_model_get_ptr(device)] ?: @"";
                NSString *serial = sr_dev_inst_sernum_get_ptr != NULL ? ([SigrokBridge stringFromCString:sr_dev_inst_sernum_get_ptr(device)] ?: @"") : @"";
                NSString *connection = sr_dev_inst_connid_get_ptr != NULL ? ([SigrokBridge stringFromCString:sr_dev_inst_connid_get_ptr(device)] ?: @"") : @"";
                NSUInteger channelCount = [SigrokBridge countList:sr_dev_inst_channels_get_ptr(device)];
                NSString *identifier = [SigrokBridge deviceIdentifierWithDriverName:driverName connection:connection serial:serial vendor:vendor model:model];

                if (![SigrokBridge isLikelyFX2AnalyzerWithDriverName:driverName driverLongName:driverLongName vendor:vendor model:model]) {
                    continue;
                }

                NSDictionary *metadata = @{
                    @"id": identifier,
                    @"displayName": [SigrokBridge displayNameWithVendor:vendor model:model driverName:driverName driverLongName:driverLongName],
                    @"driverName": driverName,
                    @"driverLongName": driverLongName,
                    @"vendor": vendor,
                    @"model": model,
                    @"serialNumber": serial,
                    @"connectionID": connection,
                    @"channelCount": @(MAX(channelCount, (NSUInteger)1)),
                    @"requiresRuntimeFirmware": @NO
                };

                newPointers[identifier] = [NSValue valueWithPointer:device];
                newMetadata[identifier] = metadata;
            }

            if (g_slist_free_ptr != NULL && scanned != NULL) {
                g_slist_free_ptr(scanned);
            }
        }

        _devicePointers = newPointers;
        _deviceMetadata = newMetadata;
        return _deviceMetadata.allValues;
    }
}

- (BOOL)validateDeviceWithID:(NSString *)deviceID
                      error:(NSError * _Nullable __autoreleasing *)error {
    @synchronized (self) {
        if (_context == NULL) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper"
                                             code:120
                                         userInfo:[SigrokBridge userInfoForSigrokFailureWithCode:120
                                                                                   description:@"libsigrok is unavailable on this Mac"
                                                                                   diagnostics:@"SigrokBridge context was nil while validating device"]];
            }
            return NO;
        }

        NSValue *deviceValue = _devicePointers[deviceID];
        if (deviceValue == nil) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper"
                                             code:121
                                         userInfo:[SigrokBridge userInfoForSigrokFailureWithCode:121
                                                                                   description:@"The selected analyzer is no longer available"
                                                                                   diagnostics:[NSString stringWithFormat:@"No scanned sigrok device found for %@", deviceID]]];
            }
            return NO;
        }

        sr_dev_open_fn sr_dev_open_ptr = (sr_dev_open_fn)[self sigrokSymbol:"sr_dev_open"];
        sr_dev_close_fn sr_dev_close_ptr = (sr_dev_close_fn)[self sigrokSymbol:"sr_dev_close"];
        if (sr_dev_open_ptr == NULL || sr_dev_close_ptr == NULL) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper"
                                             code:122
                                         userInfo:[SigrokBridge userInfoForSigrokFailureWithCode:122
                                                                                   description:@"Required sigrok runtime symbols are missing"
                                                                                   diagnostics:@"validateDeviceWithID required sr_dev_open/sr_dev_close"]];
            }
            return NO;
        }

        struct sr_dev_inst *device = (struct sr_dev_inst *)deviceValue.pointerValue;
        int openStatus = sr_dev_open_ptr(device);
        if (openStatus != SR_OK) {
            if (error != NULL) {
                NSDictionary *metadata = _deviceMetadata[deviceID] ?: @{};
                NSString *driverName = metadata[@"driverName"] ?: @"unknown";
                NSString *connectionID = metadata[@"connectionID"] ?: @"<unknown>";
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper"
                                             code:123
                                         userInfo:[SigrokBridge userInfoForSigrokFailureWithCode:123
                                                                                   description:@"The analyzer was found but could not be opened"
                                                                                   diagnostics:[NSString stringWithFormat:@"sr_dev_open failed for driver=%@ conn=%@ status=%d", driverName, connectionID, openStatus]]];
            }
            return NO;
        }

        sr_dev_close_ptr(device);
        return YES;
    }
}

- (BOOL)startCaptureWithID:(NSString *)captureID
                  deviceID:(NSString *)deviceID
              sampleRateHz:(unsigned long long)sampleRateHz
              channelCount:(NSInteger)channelCount
                 limitMode:(NSString *)limitMode
                limitValue:(NSInteger)limitValue
               triggerKind:(NSString *)triggerKind
            triggerChannel:(NSInteger)triggerChannel
                     error:(NSError * _Nullable __autoreleasing *)error {
    @synchronized (self) {
        if (_context == NULL) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:100 userInfo:@{NSLocalizedDescriptionKey: @"libsigrok context unavailable"}];
            }
            return NO;
        }

        NSValue *deviceValue = _devicePointers[deviceID];
        if (deviceValue == nil) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:101 userInfo:@{NSLocalizedDescriptionKey: @"Selected sigrok device is no longer available"}];
            }
            return NO;
        }

        sr_dev_open_fn sr_dev_open_ptr = (sr_dev_open_fn)[self sigrokSymbol:"sr_dev_open"];
        sr_dev_close_fn sr_dev_close_ptr = (sr_dev_close_fn)[self sigrokSymbol:"sr_dev_close"];
        sr_dev_inst_channels_get_fn sr_dev_inst_channels_get_ptr = (sr_dev_inst_channels_get_fn)[self sigrokSymbol:"sr_dev_inst_channels_get"];
        sr_dev_channel_enable_fn sr_dev_channel_enable_ptr = (sr_dev_channel_enable_fn)[self sigrokSymbol:"sr_dev_channel_enable"];
        sr_config_set_fn sr_config_set_ptr = (sr_config_set_fn)[self sigrokSymbol:"sr_config_set"];
        sr_config_commit_fn sr_config_commit_ptr = (sr_config_commit_fn)[self sigrokSymbol:"sr_config_commit"];
        sr_session_new_fn sr_session_new_ptr = (sr_session_new_fn)[self sigrokSymbol:"sr_session_new"];
        sr_session_destroy_fn sr_session_destroy_ptr = (sr_session_destroy_fn)[self sigrokSymbol:"sr_session_destroy"];
        sr_session_dev_add_fn sr_session_dev_add_ptr = (sr_session_dev_add_fn)[self sigrokSymbol:"sr_session_dev_add"];
        sr_session_datafeed_callback_add_fn sr_session_datafeed_callback_add_ptr = (sr_session_datafeed_callback_add_fn)[self sigrokSymbol:"sr_session_datafeed_callback_add"];
        sr_session_start_fn sr_session_start_ptr = (sr_session_start_fn)[self sigrokSymbol:"sr_session_start"];
        sr_session_run_fn sr_session_run_ptr = (sr_session_run_fn)[self sigrokSymbol:"sr_session_run"];
        g_variant_new_uint64_fn g_variant_new_uint64_ptr = (g_variant_new_uint64_fn)[self glibSymbol:"g_variant_new_uint64"];
        g_variant_unref_fn g_variant_unref_ptr = (g_variant_unref_fn)[self glibSymbol:"g_variant_unref"];

        if (sr_dev_open_ptr == NULL || sr_dev_close_ptr == NULL || sr_dev_inst_channels_get_ptr == NULL || sr_dev_channel_enable_ptr == NULL || sr_config_set_ptr == NULL || sr_session_new_ptr == NULL || sr_session_destroy_ptr == NULL || sr_session_dev_add_ptr == NULL || sr_session_datafeed_callback_add_ptr == NULL || sr_session_start_ptr == NULL || sr_session_run_ptr == NULL || g_variant_new_uint64_ptr == NULL || g_variant_unref_ptr == NULL) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:102 userInfo:@{NSLocalizedDescriptionKey: @"Required sigrok runtime symbols are missing"}];
            }
            return NO;
        }

        struct sr_dev_inst *device = (struct sr_dev_inst *)deviceValue.pointerValue;
        if (sr_dev_open_ptr(device) != SR_OK) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:103 userInfo:@{NSLocalizedDescriptionKey: @"Could not open the selected sigrok device"}];
            }
            return NO;
        }

        GSList *channels = sr_dev_inst_channels_get_ptr(device);
        NSInteger index = 0;
        struct sr_channel *triggerChannelPointer = NULL;
        for (GSList *node = channels; node != NULL; node = node->next, index++) {
            sr_dev_channel_enable_ptr((struct sr_channel *)node->data, index < channelCount ? 1 : 0);
            if (index == triggerChannel) {
                triggerChannelPointer = (struct sr_channel *)node->data;
            }
        }

        int triggerMatch = 0;
        if ([triggerKind isEqualToString:@"rising"]) {
            triggerMatch = SR_TRIGGER_RISING;
        } else if ([triggerKind isEqualToString:@"falling"]) {
            triggerMatch = SR_TRIGGER_FALLING;
        }
        if (triggerMatch != 0 && (triggerChannelPointer == NULL || triggerChannel >= channelCount)) {
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:110 userInfo:@{NSLocalizedDescriptionKey: @"The trigger channel is not part of this capture"}];
            }
            return NO;
        }

        GVariant *sampleRateVariant = g_variant_new_uint64_ptr(sampleRateHz);
        int configStatus = sr_config_set_ptr(device, NULL, SR_CONF_SAMPLERATE, sampleRateVariant);
        g_variant_unref_ptr(sampleRateVariant);
        if (configStatus != SR_OK) {
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:104 userInfo:@{NSLocalizedDescriptionKey: @"Could not configure sample rate on the selected sigrok device"}];
            }
            return NO;
        }

        uint64_t limitSamples = [limitMode isEqualToString:@"sampleCount"]
            ? (uint64_t)MAX(limitValue, 1)
            : MAX((sampleRateHz * (unsigned long long)MAX(limitValue, 1)) / 1000ULL, 1ULL);
        uint32_t limitKey = [limitMode isEqualToString:@"sampleCount"] ? SR_CONF_LIMIT_SAMPLES : SR_CONF_LIMIT_MSEC;
        GVariant *limitVariant = g_variant_new_uint64_ptr((uint64_t)MAX(limitValue, 1));
        configStatus = sr_config_set_ptr(device, NULL, limitKey, limitVariant);
        g_variant_unref_ptr(limitVariant);

        // Some FX2-class drivers expose sample-count limits but reject millisecond limits.
        if (configStatus != SR_OK && ![limitMode isEqualToString:@"sampleCount"]) {
            GVariant *fallbackLimitVariant = g_variant_new_uint64_ptr(limitSamples);
            configStatus = sr_config_set_ptr(device, NULL, SR_CONF_LIMIT_SAMPLES, fallbackLimitVariant);
            g_variant_unref_ptr(fallbackLimitVariant);
            limitKey = SR_CONF_LIMIT_SAMPLES;
        }

        if (configStatus != SR_OK) {
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper"
                                             code:105
                                         userInfo:[SigrokBridge userInfoForSigrokFailureWithCode:105
                                                                                   description:@"Could not configure capture limit on the selected sigrok device"
                                                                                   diagnostics:[NSString stringWithFormat:@"limit mode=%@ resolvedKey=%u requestedValue=%ld computedSamples=%llu status=%d", limitMode, limitKey, (long)limitValue, limitSamples, configStatus]]];
            }
            return NO;
        }

        if (triggerMatch != 0) {
            // Keep some context before the trigger. Drivers without this setting simply start at the trigger.
            GVariant *ratioVariant = g_variant_new_uint64_ptr(LFH_PRE_TRIGGER_PERCENT);
            sr_config_set_ptr(device, NULL, SR_CONF_CAPTURE_RATIO, ratioVariant);
            g_variant_unref_ptr(ratioVariant);
        }

        if (sr_config_commit_ptr != NULL && sr_config_commit_ptr(device) != SR_OK) {
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:106 userInfo:@{NSLocalizedDescriptionKey: @"Could not apply capture settings to the selected sigrok device"}];
            }
            return NO;
        }

        struct sr_session *session = NULL;
        if (sr_session_new_ptr(_context, &session) != SR_OK || session == NULL) {
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:107 userInfo:@{NSLocalizedDescriptionKey: @"Could not create a sigrok session"}];
            }
            return NO;
        }

        if (sr_session_dev_add_ptr(session, device) != SR_OK) {
            sr_session_destroy_ptr(session);
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:108 userInfo:@{NSLocalizedDescriptionKey: @"Could not attach the selected device to a sigrok session"}];
            }
            return NO;
        }

        struct sr_trigger *trigger = NULL;
        if (triggerMatch != 0) {
            sr_trigger_new_fn sr_trigger_new_ptr = (sr_trigger_new_fn)[self sigrokSymbol:"sr_trigger_new"];
            sr_trigger_free_fn sr_trigger_free_ptr = (sr_trigger_free_fn)[self sigrokSymbol:"sr_trigger_free"];
            sr_trigger_stage_add_fn sr_trigger_stage_add_ptr = (sr_trigger_stage_add_fn)[self sigrokSymbol:"sr_trigger_stage_add"];
            sr_trigger_match_add_fn sr_trigger_match_add_ptr = (sr_trigger_match_add_fn)[self sigrokSymbol:"sr_trigger_match_add"];
            sr_session_trigger_set_fn sr_session_trigger_set_ptr = (sr_session_trigger_set_fn)[self sigrokSymbol:"sr_session_trigger_set"];

            BOOL triggerConfigured = NO;
            if (sr_trigger_new_ptr != NULL && sr_trigger_free_ptr != NULL && sr_trigger_stage_add_ptr != NULL && sr_trigger_match_add_ptr != NULL && sr_session_trigger_set_ptr != NULL) {
                trigger = sr_trigger_new_ptr(NULL);
                struct sr_trigger_stage *stage = trigger != NULL ? sr_trigger_stage_add_ptr(trigger) : NULL;
                triggerConfigured = stage != NULL
                    && sr_trigger_match_add_ptr(stage, triggerChannelPointer, triggerMatch, 0) == SR_OK
                    && sr_session_trigger_set_ptr(session, trigger) == SR_OK;
                if (!triggerConfigured && trigger != NULL) {
                    sr_trigger_free_ptr(trigger);
                    trigger = NULL;
                }
            }

            if (!triggerConfigured) {
                sr_session_destroy_ptr(session);
                sr_dev_close_ptr(device);
                if (error != NULL) {
                    *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:111 userInfo:@{NSLocalizedDescriptionKey: @"Could not arm the edge trigger on the selected sigrok device"}];
                }
                return NO;
            }
        }

        LFHSigrokCaptureState *state = [LFHSigrokCaptureState new];
        state.trigger = trigger;
        state.bridge = self;
        state.captureID = captureID;
        state.session = session;
        state.device = device;
        state.sampleRateHz = sampleRateHz;
        state.channelCount = channelCount;
        state.expectedSamples = [limitMode isEqualToString:@"sampleCount"] ? (NSUInteger)MAX(limitValue, 1) : (NSUInteger)MAX((sampleRateHz * (unsigned long long)MAX(limitValue, 1)) / 1000ULL, 1ULL);
        state.pendingEvents = [NSMutableArray arrayWithObject:[SigrokBridge headerEventWithChannelCount:channelCount sampleRateHz:sampleRateHz]];

        if (sr_session_datafeed_callback_add_ptr(session, LFHSigrokDatafeedCallback, (__bridge void *)state) != SR_OK) {
            sr_session_destroy_ptr(session);
            [self freeTriggerOfState:state];
            sr_dev_close_ptr(device);
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"LogicFlowAcquisitionHelper" code:109 userInfo:@{NSLocalizedDescriptionKey: @"Could not register the sigrok data callback"}];
            }
            return NO;
        }

        _captureStates[captureID] = state;

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            int startStatus = sr_session_start_ptr(session);
            int runStatus = startStatus == SR_OK ? sr_session_run_ptr(session) : startStatus;
            [self finalizeCaptureState:state result:(startStatus == SR_OK ? runStatus : startStatus)];
        });

        return YES;
    }
}

- (nullable NSDictionary *)pollCaptureWithID:(NSString *)captureID {
    @synchronized (self) {
        LFHSigrokCaptureState *state = _captureStates[captureID];
        if (state == nil) {
            return nil;
        }

        NSUInteger batchCount = MIN(state.pendingEvents.count, 6);
        NSArray<NSDictionary *> *events = batchCount > 0 ? [state.pendingEvents subarrayWithRange:NSMakeRange(0, batchCount)] : @[];
        if (batchCount > 0) {
            [state.pendingEvents removeObjectsInRange:NSMakeRange(0, batchCount)];
        }

        BOOL isTerminal = state.terminal && state.pendingEvents.count == 0;
        NSDictionary *response = @{
            @"events": events,
            @"isTerminal": @(isTerminal),
            @"terminalError": isTerminal && state.terminalError != nil ? state.terminalError : [NSNull null]
        };

        if (isTerminal) {
            [_captureStates removeObjectForKey:captureID];
        }

        return response;
    }
}

- (void)stopCaptureWithID:(NSString *)captureID {
    [self stopOrCancelCaptureWithID:captureID preserveTerminalEvent:YES];
}

- (void)cancelCaptureWithID:(NSString *)captureID {
    [self stopOrCancelCaptureWithID:captureID preserveTerminalEvent:NO];
}

- (void)stopOrCancelCaptureWithID:(NSString *)captureID preserveTerminalEvent:(BOOL)preserveTerminalEvent {
    @synchronized (self) {
        LFHSigrokCaptureState *state = _captureStates[captureID];
        if (state == nil) {
            return;
        }

        sr_session_stop_fn sr_session_stop_ptr = (sr_session_stop_fn)[self sigrokSymbol:"sr_session_stop"];
        if (sr_session_stop_ptr != NULL && state.session != NULL) {
            sr_session_stop_ptr(state.session);
        }

        if (!preserveTerminalEvent) {
            [_captureStates removeObjectForKey:captureID];
            return;
        }

        if (!state.terminal) {
            [state.pendingEvents addObject:[SigrokBridge captureEndedEvent]];
            state.terminal = YES;
        }
    }
}

- (void)cancelAllCaptures {
    NSArray<NSString *> *captureIDs;
    @synchronized (self) {
        captureIDs = _captureStates.allKeys;
    }

    for (NSString *captureID in captureIDs) {
        [self cancelCaptureWithID:captureID];
    }
}

- (void)appendEvent:(NSDictionary *)event toCaptureState:(LFHSigrokCaptureState *)state {
    @synchronized (self) {
        LFHSigrokCaptureState *current = _captureStates[state.captureID];
        if (current == state && !state.terminal) {
            [state.pendingEvents addObject:event];
        }
    }
}

/// The session only borrows the trigger, so it is freed after the session is gone.
- (void)freeTriggerOfState:(LFHSigrokCaptureState *)state {
    if (state.trigger == NULL) {
        return;
    }
    sr_trigger_free_fn sr_trigger_free_ptr = (sr_trigger_free_fn)[self sigrokSymbol:"sr_trigger_free"];
    if (sr_trigger_free_ptr != NULL) {
        sr_trigger_free_ptr(state.trigger);
    }
    state.trigger = NULL;
}

- (void)finalizeCaptureState:(LFHSigrokCaptureState *)state result:(int)result {
    sr_session_destroy_fn sr_session_destroy_ptr = (sr_session_destroy_fn)[self sigrokSymbol:"sr_session_destroy"];
    sr_dev_close_fn sr_dev_close_ptr = (sr_dev_close_fn)[self sigrokSymbol:"sr_dev_close"];

    @synchronized (self) {
        LFHSigrokCaptureState *current = _captureStates[state.captureID];
        if (current != state) {
            return;
        }

        if (!state.terminal) {
            if (result == SR_OK) {
                [state.pendingEvents addObject:[SigrokBridge captureEndedEvent]];
            } else {
                state.terminalError = [SigrokBridge errorDictionaryWithTitle:@"Real capture failed" body:@"libsigrok stopped the current acquisition before completion." diagnostics:[NSString stringWithFormat:@"sr_session_run returned %d", result]];
            }
            state.terminal = YES;
        }

        if (state.session != NULL && sr_session_destroy_ptr != NULL) {
            sr_session_destroy_ptr(state.session);
            state.session = NULL;
        }
        [self freeTriggerOfState:state];
        if (state.device != NULL && sr_dev_close_ptr != NULL) {
            sr_dev_close_ptr(state.device);
            state.device = NULL;
        }
    }
}

@end

static NSArray<NSNumber *> *LFHSigrokSamplesFromLogicPacket(const struct sr_datafeed_logic *logic) {
    if (logic == NULL || logic->data == NULL || logic->unitsize == 0) {
        return @[];
    }

    NSUInteger sampleCount = (NSUInteger)(logic->length / logic->unitsize);
    NSMutableArray<NSNumber *> *samples = [NSMutableArray arrayWithCapacity:sampleCount];
    const uint8_t *bytes = (const uint8_t *)logic->data;

    for (NSUInteger index = 0; index < sampleCount; index++) {
        uint16_t value = 0;
        if (logic->unitsize == 1) {
            value = bytes[index];
        } else {
            memcpy(&value, bytes + (index * logic->unitsize), MIN((NSUInteger)logic->unitsize, sizeof(uint16_t)));
        }
        [samples addObject:@(value)];
    }

    return samples;
}

static void LFHSigrokDatafeedCallback(const struct sr_dev_inst *sdi, const struct sr_datafeed_packet *packet, void *cb_data) {
    _Pragma("unused(sdi)")
    LFHSigrokCaptureState *state = (__bridge LFHSigrokCaptureState *)cb_data;
    SigrokBridge *bridge = state.bridge;
    if (packet == NULL || bridge == nil) {
        return;
    }

    switch (packet->type) {
    case SR_DF_TRIGGER:
        [bridge appendEvent:[SigrokBridge triggerEventWithSampleIndex:state.emittedSamples] toCaptureState:state];
        break;
    case SR_DF_LOGIC: {
        const struct sr_datafeed_logic *logic = (const struct sr_datafeed_logic *)packet->payload;
        NSArray<NSNumber *> *samples = LFHSigrokSamplesFromLogicPacket(logic);
        if (samples.count == 0) {
            break;
        }

        NSDictionary *logicEvent = [SigrokBridge logicChunkEventWithStartSampleIndex:state.emittedSamples
                                                                           sampleRate:state.sampleRateHz
                                                                         channelCount:state.channelCount
                                                                            unitSize:logic->unitsize
                                                                             samples:samples];
        [bridge appendEvent:logicEvent toCaptureState:state];
        state.emittedSamples += samples.count;
        double progress = state.expectedSamples > 0 ? (double)state.emittedSamples / (double)state.expectedSamples : 0.0;
        [bridge appendEvent:[SigrokBridge progressEventWithValue:progress] toCaptureState:state];
        break;
    }
    case SR_DF_END:
        [bridge appendEvent:[SigrokBridge captureEndedEvent] toCaptureState:state];
        @synchronized (bridge) {
            state.terminal = YES;
        }
        break;
    case SR_DF_HEADER:
    default:
        break;
    }
}
