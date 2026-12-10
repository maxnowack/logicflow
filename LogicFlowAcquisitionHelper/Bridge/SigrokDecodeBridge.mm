#import "SigrokDecodeBridge.h"

#include <dlfcn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <functional>
#include <vector>

// Types and constants copied from libsigrokdecode.h of libsigrokdecode 0.5.3 (the
// bundled version) and from glib's gslist.h, gvariant.h and ghash.h. A layout or a
// value that is off compiles, links and reads the wrong fields at runtime.

typedef struct _LFDGSList {
    void *data;
    struct _LFDGSList *next;
} LFDGSList;
typedef struct _GVariant GVariant;
typedef struct _GHashTable GHashTable;
typedef unsigned int (*LFDGHashFunc)(const void *key);
typedef int (*LFDGEqualFunc)(const void *a, const void *b);
typedef void (*LFDGDestroyNotify)(void *data);

// libsigrokdecode.h: enum srd_error_code
static const int SRD_OK = 0;
// libsigrokdecode.h: enum srd_loglevel
static const int SRD_LOG_WARN = 2;
// libsigrokdecode.h: enum srd_output_type
static const int SRD_OUTPUT_ANN = 0;
// libsigrokdecode.h: enum srd_configkey
static const int SRD_CONF_SAMPLERATE = 10000;

// libsigrokdecode.h: struct srd_decoder
struct srd_decoder {
    char *id;
    char *name;
    char *longname;
    char *desc;
    char *license;
    LFDGSList *inputs;
    LFDGSList *outputs;
    LFDGSList *channels;
    LFDGSList *opt_channels;
    LFDGSList *annotations;
    LFDGSList *annotation_rows;
    LFDGSList *binary;
    LFDGSList *options;
    void *py_mod;
    void *py_dec;
};

// libsigrokdecode.h: struct srd_channel
struct srd_channel {
    char *id;
    char *name;
    char *desc;
    int order;
};

// libsigrokdecode.h: struct srd_decoder_option
struct srd_decoder_option {
    char *id;
    char *desc;
    GVariant *def;
    LFDGSList *values;
};

// libsigrokdecode.h: struct srd_decoder_annotation_row
struct srd_decoder_annotation_row {
    char *id;
    char *desc;
    LFDGSList *ann_classes;
};

// libsigrokdecode.h: struct srd_proto_data and struct srd_proto_data_annotation
struct srd_proto_data {
    uint64_t start_sample;
    uint64_t end_sample;
    void *pdo;
    void *data;
};
struct srd_proto_data_annotation {
    int ann_class;
    char **ann_text;
};

struct srd_session;

// libsigrokdecode.h: struct srd_decoder_inst, the leading field only; the bridge reads
// nothing past it and never allocates one.
struct srd_decoder_inst {
    struct srd_decoder *decoder;
};

// libsigrokdecode.h: struct srd_pd_output, the leading fields up to `di`.
struct srd_pd_output {
    int pdo_id;
    int output_type;
    struct srd_decoder_inst *di;
};

typedef void (*srd_pd_output_callback)(struct srd_proto_data *pdata, void *cb_data);
typedef int (*srd_log_callback)(void *cb_data, int loglevel, const char *format, va_list args);

typedef int (*srd_init_fn)(const char *path);
typedef int (*srd_decoder_load_all_fn)(void);
typedef const LFDGSList *(*srd_decoder_list_fn)(void);
typedef struct srd_decoder *(*srd_decoder_get_by_id_fn)(const char *id);
typedef int (*srd_session_new_fn)(struct srd_session **sess);
typedef int (*srd_session_start_fn)(struct srd_session *sess);
typedef int (*srd_session_metadata_set_fn)(struct srd_session *sess, int key, GVariant *data);
typedef int (*srd_session_send_fn)(struct srd_session *sess, uint64_t abs_start_samplenum, uint64_t abs_end_samplenum, const uint8_t *inbuf, uint64_t inbuflen, uint64_t unitsize);
typedef int (*srd_session_destroy_fn)(struct srd_session *sess);
typedef int (*srd_pd_output_callback_add_fn)(struct srd_session *sess, int output_type, srd_pd_output_callback cb, void *cb_data);
typedef struct srd_decoder_inst *(*srd_inst_new_fn)(struct srd_session *sess, const char *id, GHashTable *options);
typedef int (*srd_inst_channel_set_all_fn)(struct srd_decoder_inst *di, GHashTable *channels);
typedef int (*srd_inst_stack_fn)(struct srd_session *sess, struct srd_decoder_inst *di_from, struct srd_decoder_inst *di_to);
typedef int (*srd_log_callback_set_fn)(srd_log_callback cb, void *cb_data);
typedef int (*srd_log_loglevel_set_fn)(int loglevel);
typedef const char *(*srd_strerror_fn)(int error_code);

typedef GHashTable *(*g_hash_table_new_full_fn)(LFDGHashFunc hash, LFDGEqualFunc equal, LFDGDestroyNotify key_destroy, LFDGDestroyNotify value_destroy);
typedef int (*g_hash_table_insert_fn)(GHashTable *table, void *key, void *value);
typedef void (*g_hash_table_destroy_fn)(GHashTable *table);
typedef char *(*g_strdup_fn)(const char *str);
typedef GVariant *(*g_variant_new_int32_fn)(int32_t value);
typedef GVariant *(*g_variant_new_int64_fn)(int64_t value);
typedef GVariant *(*g_variant_new_uint64_fn)(uint64_t value);
typedef GVariant *(*g_variant_new_double_fn)(double value);
typedef GVariant *(*g_variant_new_string_fn)(const char *string);
typedef GVariant *(*g_variant_ref_sink_fn)(GVariant *value);
typedef void (*g_variant_unref_fn)(GVariant *value);
typedef const char *(*g_variant_get_type_string_fn)(GVariant *value);
typedef int64_t (*g_variant_get_int64_fn)(GVariant *value);
typedef int32_t (*g_variant_get_int32_fn)(GVariant *value);
typedef uint64_t (*g_variant_get_uint64_fn)(GVariant *value);
typedef double (*g_variant_get_double_fn)(GVariant *value);
typedef const char *(*g_variant_get_string_fn)(GVariant *value, size_t *length);

/// Runs `cleanup` when the scope ends, on every path out of a decode.
class LFDScopeExit {
public:
    explicit LFDScopeExit(std::function<void()> cleanup) : cleanup_(std::move(cleanup)) {}
    ~LFDScopeExit() { if (cleanup_) cleanup_(); }
    LFDScopeExit(const LFDScopeExit &) = delete;
    LFDScopeExit &operator=(const LFDScopeExit &) = delete;
private:
    std::function<void()> cleanup_;
};

/// State the annotation callback writes into during one decode.
struct LFDDecodeContext {
    NSMutableArray<NSDictionary *> *annotations;
    /// Per decoder ID: rowOfClass, classIDs (annotation class IDs by index, e.g.
    /// `address-write`) and rowDescriptions, from -classTablesForDecoder:.
    NSDictionary<NSString *, NSDictionary *> *tables;
    /// The decoder that reads the channels; `visibleRows` applies to it only.
    NSString *baseDecoderID;
    NSSet<NSString *> *visibleRows;
    NSInteger limit;
    /// Annotations kept so far, across every feed of a stream.
    NSInteger count;
    BOOL truncated;
};

static void LFDAnnotationCallback(struct srd_proto_data *pdata, void *cb_data) {
    LFDDecodeContext *context = (LFDDecodeContext *)cb_data;
    if (context == NULL || pdata == NULL || pdata->data == NULL || context->truncated) {
        return;
    }
    struct srd_proto_data_annotation *annotation = (struct srd_proto_data_annotation *)pdata->data;
    struct srd_pd_output *output = (struct srd_pd_output *)pdata->pdo;
    NSString *decoderID = context->baseDecoderID;
    if (output != NULL && output->di != NULL && output->di->decoder != NULL && output->di->decoder->id != NULL) {
        decoderID = [NSString stringWithUTF8String:output->di->decoder->id] ?: decoderID;
    }
    NSDictionary *tables = context->tables[decoderID] ?: context->tables[context->baseDecoderID];
    NSDictionary<NSNumber *, NSString *> *rowOfClass = tables[@"rowOfClass"];
    NSArray<NSString *> *classIDs = tables[@"classIDs"];
    NSDictionary<NSString *, NSString *> *rowDescriptions = tables[@"rowDescriptions"];
    NSString *row = rowOfClass[@(annotation->ann_class)] ?: [NSString stringWithFormat:@"class-%d", annotation->ann_class];
    if ([decoderID isEqualToString:context->baseDecoderID] && context->visibleRows != nil && ![context->visibleRows containsObject:row]) {
        return;
    }
    if (context->count >= context->limit) {
        context->truncated = YES;
        return;
    }
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (char **text = annotation->ann_text; text != NULL && *text != NULL; text++) {
        NSString *value = [NSString stringWithUTF8String:*text];
        if (value.length > 0) {
            [texts addObject:value];
        }
    }
    if (texts.count == 0) {
        return;
    }
    context->count += 1;
    [context->annotations addObject:@{
        @"start": @(pdata->start_sample),
        @"end": @(pdata->end_sample),
        @"decoder": decoderID,
        @"row": row,
        @"rowDesc": rowDescriptions[row] ?: row,
        @"class": annotation->ann_class >= 0 && annotation->ann_class < (int)classIDs.count
            ? classIDs[annotation->ann_class]
            : [NSString stringWithFormat:@"class-%d", annotation->ann_class],
        @"texts": texts
    }];
}

/// Error output of the running decode; decoders report exceptions through the log.
static NSMutableString *LFDLogBuffer = nil;

static int LFDLogCallback(void *cb_data, int loglevel, const char *format, va_list args) {
    (void)cb_data;
    if (loglevel > SRD_LOG_WARN || LFDLogBuffer == nil || format == NULL) {
        return SRD_OK;
    }
    char *message = NULL;
    if (vasprintf(&message, format, args) >= 0 && message != NULL) {
        if (LFDLogBuffer.length < 8192) {
            [LFDLogBuffer appendFormat:@"%s\n", message];
        }
        free(message);
    }
    return SRD_OK;
}

@interface SigrokDecodeBridge ()
- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message details:(nullable NSString *)details;
@end

@implementation LFDDecodeStream {
@public
    SigrokDecodeBridge *_bridge;
    struct srd_session *_session;
    LFDDecodeContext *_context;
    GHashTable *_optionTable;
    std::vector<GHashTable *> _stackedOptionTables;
    GHashTable *_channelTable;
    uint64_t _unitSize;
    /// Samples sent so far; libsigrokdecode numbers samples from the start of the stream.
    uint64_t _sent;
    srd_session_send_fn _session_send;
    srd_session_destroy_fn _session_destroy;
    g_hash_table_destroy_fn _hash_destroy;
    srd_strerror_fn _strerror;
}

- (BOOL)truncated {
    return _context != NULL && _context->truncated;
}

- (NSArray<NSDictionary *> *)feedSamples:(NSData *)samples error:(NSError **)error {
    if (_session == NULL || _context == NULL || samples.length % _unitSize != 0) {
        if (error != NULL) {
            *error = [_bridge errorWithCode:4 message:@"The capture could not be decoded" details:@"Invalid samples for this stream"];
        }
        return nil;
    }
    LFDLogBuffer = [NSMutableString string];
    LFDScopeExit clearLog([]() { LFDLogBuffer = nil; });
    const uint8_t *bytes = (const uint8_t *)samples.bytes;
    uint64_t sampleCount = samples.length / _unitSize;
    const uint64_t chunkSamples = 1 << 20;
    for (uint64_t start = 0; start < sampleCount && !_context->truncated; start += chunkSamples) {
        uint64_t end = MIN(start + chunkSamples, sampleCount);
        int result = _session_send(_session, _sent + start, _sent + end, bytes + start * _unitSize, (end - start) * _unitSize, _unitSize);
        if (result != SRD_OK) {
            NSString *details = LFDLogBuffer.length > 0 ? [LFDLogBuffer copy]
                : [NSString stringWithFormat:@"srd_session_send: %s", _strerror != NULL ? _strerror(result) : "error"];
            if (error != NULL) {
                *error = [_bridge errorWithCode:10 message:@"The decoder stopped on this signal" details:details];
            }
            return nil;
        }
    }
    _sent += sampleCount;
    NSArray<NSDictionary *> *annotations = [_context->annotations copy];
    [_context->annotations removeAllObjects];
    return annotations;
}

- (void)dealloc {
    if (_session != NULL) {
        _session_destroy(_session);
    }
    if (_hash_destroy != NULL) {
        _hash_destroy(_optionTable);
        for (GHashTable *table : _stackedOptionTables) {
            _hash_destroy(table);
        }
        _hash_destroy(_channelTable);
    }
    delete _context;
}

@end

@implementation SigrokDecodeBridge {
    void *_decodeHandle;
    void *_glibHandle;
    NSString *_decodersPath;
    BOOL _initialized;
    NSArray<NSDictionary *> *_catalog;
}

- (instancetype)initWithFrameworksPath:(NSString *)frameworksPath
                          decodersPath:(NSString *)decodersPath
                            pythonHome:(NSString *)pythonHome {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _decodersPath = [decodersPath copy];

    // The bundled interpreter must not pick up the user's Python setup.
    if (pythonHome != nil && [[NSFileManager defaultManager] fileExistsAtPath:pythonHome]) {
        setenv("PYTHONHOME", pythonHome.fileSystemRepresentation, 1);
    }
    setenv("PYTHONNOUSERSITE", "1", 1);
    setenv("PYTHONDONTWRITEBYTECODE", "1", 1);
    unsetenv("PYTHONPATH");
    unsetenv("PYTHONSTARTUP");

    NSMutableArray<NSString *> *decodeCandidates = [NSMutableArray array];
    NSMutableArray<NSString *> *glibCandidates = [NSMutableArray array];
    if (frameworksPath != nil) {
        [decodeCandidates addObject:[frameworksPath stringByAppendingPathComponent:@"libsigrokdecode.4.dylib"]];
        [glibCandidates addObject:[frameworksPath stringByAppendingPathComponent:@"libglib-2.0.0.dylib"]];
    }
    [decodeCandidates addObjectsFromArray:@[@"/opt/homebrew/opt/libsigrokdecode/lib/libsigrokdecode.4.dylib", @"/usr/local/lib/libsigrokdecode.4.dylib"]];
    [glibCandidates addObjectsFromArray:@[@"/opt/homebrew/opt/glib/lib/libglib-2.0.0.dylib", @"/usr/local/lib/libglib-2.0.0.dylib"]];

    for (NSString *candidate in decodeCandidates) {
        _decodeHandle = dlopen(candidate.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (_decodeHandle != NULL) {
            _libraryPath = [candidate copy];
            break;
        }
    }
    for (NSString *candidate in glibCandidates) {
        _glibHandle = dlopen(candidate.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (_glibHandle != NULL) {
            break;
        }
    }
    if (_decodeHandle == NULL || _glibHandle == NULL) {
        const char *reason = dlerror();
        _unavailableReason = [NSString stringWithFormat:@"libsigrokdecode not loaded: %s", reason != NULL ? reason : "not found"];
    }
    return self;
}

- (void *)srd:(const char *)name {
    return _decodeHandle != NULL ? dlsym(_decodeHandle, name) : NULL;
}

- (void *)glib:(const char *)name {
    return _glibHandle != NULL ? dlsym(_glibHandle, name) : NULL;
}

/// Starts Python and loads every decoder once. libsigrokdecode is never exited: the
/// helper decodes for the app's lifetime, and Python cannot be restarted cleanly.
- (BOOL)ensureInitialized {
    if (_initialized) {
        return YES;
    }
    if (_decodeHandle == NULL || _glibHandle == NULL) {
        return NO;
    }
    srd_init_fn srd_init = (srd_init_fn)[self srd:"srd_init"];
    srd_decoder_load_all_fn load_all = (srd_decoder_load_all_fn)[self srd:"srd_decoder_load_all"];
    srd_log_callback_set_fn log_callback_set = (srd_log_callback_set_fn)[self srd:"srd_log_callback_set"];
    srd_log_loglevel_set_fn loglevel_set = (srd_log_loglevel_set_fn)[self srd:"srd_log_loglevel_set"];
    if (srd_init == NULL || load_all == NULL) {
        _unavailableReason = @"libsigrokdecode is missing srd_init or srd_decoder_load_all";
        return NO;
    }
    if (log_callback_set != NULL) {
        log_callback_set(LFDLogCallback, NULL);
    }
    if (loglevel_set != NULL) {
        loglevel_set(SRD_LOG_WARN);
    }
    int result = srd_init(_decodersPath.length > 0 ? _decodersPath.fileSystemRepresentation : NULL);
    if (result != SRD_OK) {
        _unavailableReason = [NSString stringWithFormat:@"srd_init failed (%d)", result];
        return NO;
    }
    load_all();
    _initialized = YES;
    return YES;
}

- (id)objectFromVariant:(GVariant *)variant {
    if (variant == NULL) {
        return nil;
    }
    g_variant_get_type_string_fn type_string = (g_variant_get_type_string_fn)[self glib:"g_variant_get_type_string"];
    if (type_string == NULL) {
        return nil;
    }
    const char *type = type_string(variant);
    if (strcmp(type, "s") == 0) {
        g_variant_get_string_fn get_string = (g_variant_get_string_fn)[self glib:"g_variant_get_string"];
        const char *value = get_string != NULL ? get_string(variant, NULL) : NULL;
        return value != NULL ? [NSString stringWithUTF8String:value] : nil;
    }
    if (strcmp(type, "x") == 0) {
        g_variant_get_int64_fn get = (g_variant_get_int64_fn)[self glib:"g_variant_get_int64"];
        return get != NULL ? @(get(variant)) : nil;
    }
    if (strcmp(type, "i") == 0) {
        g_variant_get_int32_fn get = (g_variant_get_int32_fn)[self glib:"g_variant_get_int32"];
        return get != NULL ? @((long long)get(variant)) : nil;
    }
    if (strcmp(type, "t") == 0) {
        g_variant_get_uint64_fn get = (g_variant_get_uint64_fn)[self glib:"g_variant_get_uint64"];
        return get != NULL ? @(get(variant)) : nil;
    }
    if (strcmp(type, "d") == 0) {
        g_variant_get_double_fn get = (g_variant_get_double_fn)[self glib:"g_variant_get_double"];
        return get != NULL ? @(get(variant)) : nil;
    }
    return nil;
}

static NSString *LFDString(const char *value) {
    return value != NULL ? ([NSString stringWithUTF8String:value] ?: @"") : @"";
}

static NSArray<NSDictionary *> *LFDChannels(LFDGSList *list) {
    NSMutableArray<NSDictionary *> *channels = [NSMutableArray array];
    for (LFDGSList *item = list; item != NULL; item = item->next) {
        struct srd_channel *channel = (struct srd_channel *)item->data;
        if (channel == NULL || channel->id == NULL) {
            continue;
        }
        [channels addObject:@{@"id": LFDString(channel->id), @"name": LFDString(channel->name), @"desc": LFDString(channel->desc)}];
    }
    return channels;
}

- (NSArray<NSDictionary *> *)decoderCatalog {
    if (_catalog != nil) {
        return _catalog;
    }
    if (![self ensureInitialized]) {
        return @[];
    }
    srd_decoder_list_fn decoder_list = (srd_decoder_list_fn)[self srd:"srd_decoder_list"];
    if (decoder_list == NULL) {
        return @[];
    }

    NSMutableArray<NSDictionary *> *catalog = [NSMutableArray array];
    for (const LFDGSList *item = decoder_list(); item != NULL; item = item->next) {
        struct srd_decoder *decoder = (struct srd_decoder *)item->data;
        if (decoder == NULL || decoder->id == NULL) {
            continue;
        }
        BOOL readsLogic = NO;
        NSMutableArray<NSString *> *inputs = [NSMutableArray array];
        NSMutableArray<NSString *> *outputs = [NSMutableArray array];
        for (LFDGSList *input = decoder->inputs; input != NULL; input = input->next) {
            if (input->data != NULL) {
                [inputs addObject:LFDString((const char *)input->data)];
                readsLogic = readsLogic || strcmp((const char *)input->data, "logic") == 0;
            }
        }
        for (LFDGSList *output = decoder->outputs; output != NULL; output = output->next) {
            if (output->data != NULL) {
                [outputs addObject:LFDString((const char *)output->data)];
            }
        }
        // Some decoders (uart) have only optional channels; a logic decoder with none reads
        // no signal. A decoder that reads another decoder's output is listed for stacking.
        if (inputs.count == 0 || (readsLogic && decoder->channels == NULL && decoder->opt_channels == NULL)) {
            continue;
        }

        NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
        for (LFDGSList *entry = decoder->options; entry != NULL; entry = entry->next) {
            struct srd_decoder_option *option = (struct srd_decoder_option *)entry->data;
            id defaultValue = option != NULL ? [self objectFromVariant:option->def] : nil;
            if (option == NULL || option->id == NULL || defaultValue == nil) {
                continue;
            }
            NSMutableArray *values = [NSMutableArray array];
            for (LFDGSList *value = option->values; value != NULL; value = value->next) {
                id object = [self objectFromVariant:(GVariant *)value->data];
                if (object != nil) {
                    [values addObject:object];
                }
            }
            [options addObject:@{@"id": LFDString(option->id), @"desc": LFDString(option->desc), @"default": defaultValue, @"values": values}];
        }

        NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
        for (LFDGSList *entry = decoder->annotation_rows; entry != NULL; entry = entry->next) {
            struct srd_decoder_annotation_row *row = (struct srd_decoder_annotation_row *)entry->data;
            if (row != NULL && row->id != NULL) {
                [rows addObject:@{@"id": LFDString(row->id), @"desc": LFDString(row->desc)}];
            }
        }

        [catalog addObject:@{
            @"id": LFDString(decoder->id),
            @"name": LFDString(decoder->name),
            @"longname": LFDString(decoder->longname),
            @"desc": LFDString(decoder->desc),
            @"channels": LFDChannels(decoder->channels),
            @"optionalChannels": LFDChannels(decoder->opt_channels),
            @"options": options,
            @"annotationRows": rows,
            @"inputs": inputs,
            @"outputs": outputs
        }];
    }
    _catalog = [catalog copy];
    return _catalog;
}

/// Converts `value` to a GVariant of the type of the option's default; libsigrokdecode
/// rejects an option whose type differs from its default.
- (GVariant *)variantForValue:(id)value likeDefault:(GVariant *)defaultValue {
    g_variant_get_type_string_fn type_string = (g_variant_get_type_string_fn)[self glib:"g_variant_get_type_string"];
    const char *type = (type_string != NULL && defaultValue != NULL) ? type_string(defaultValue) : "s";
    NSString *text = [value isKindOfClass:[NSString class]] ? value : [value description];
    if (strcmp(type, "x") == 0) {
        g_variant_new_int64_fn make = (g_variant_new_int64_fn)[self glib:"g_variant_new_int64"];
        return make != NULL ? make((int64_t)text.longLongValue) : NULL;
    }
    if (strcmp(type, "d") == 0) {
        g_variant_new_double_fn make = (g_variant_new_double_fn)[self glib:"g_variant_new_double"];
        return make != NULL ? make(text.doubleValue) : NULL;
    }
    if (strcmp(type, "s") == 0) {
        g_variant_new_string_fn make = (g_variant_new_string_fn)[self glib:"g_variant_new_string"];
        return make != NULL ? make(text.UTF8String) : NULL;
    }
    return NULL;
}

- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message details:(NSString *)details {
    return [NSError errorWithDomain:@"LogicFlowAcquisitionHelper.Decode"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message, @"details": details ?: @""}];
}

/// Which row each annotation class of `decoder` is drawn in, its class IDs by index and
/// its row descriptions. Classes outside every row get a row of their own.
- (NSDictionary *)classTablesForDecoder:(struct srd_decoder *)decoder {
    NSMutableDictionary<NSNumber *, NSString *> *rowOfClass = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *rowDescriptions = [NSMutableDictionary dictionary];
    for (LFDGSList *entry = decoder->annotation_rows; entry != NULL; entry = entry->next) {
        struct srd_decoder_annotation_row *row = (struct srd_decoder_annotation_row *)entry->data;
        if (row == NULL || row->id == NULL) {
            continue;
        }
        NSString *rowID = LFDString(row->id);
        rowDescriptions[rowID] = LFDString(row->desc);
        for (LFDGSList *cls = row->ann_classes; cls != NULL; cls = cls->next) {
            rowOfClass[@((int)(intptr_t)cls->data)] = rowID;
        }
    }
    int classIndex = 0;
    NSMutableArray<NSString *> *classIDs = [NSMutableArray array];
    for (LFDGSList *entry = decoder->annotations; entry != NULL; entry = entry->next, classIndex++) {
        // Each class is a list of two strings: its ID and its description.
        LFDGSList *pair = (LFDGSList *)entry->data;
        NSString *classID = pair != NULL ? LFDString((const char *)pair->data) : [NSString stringWithFormat:@"class-%d", classIndex];
        [classIDs addObject:classID];
        if (rowOfClass[@(classIndex)] != nil) {
            continue;
        }
        NSString *classDesc = (pair != NULL && pair->next != NULL) ? LFDString((const char *)pair->next->data) : classID;
        rowOfClass[@(classIndex)] = classID;
        rowDescriptions[classID] = classDesc;
    }

    return @{@"rowOfClass": rowOfClass, @"classIDs": classIDs, @"rowDescriptions": rowDescriptions};
}

/// The options of `decoder` the caller set, typed like their defaults. The caller destroys
/// the table.
- (GHashTable *)newOptionTableForDecoder:(struct srd_decoder *)decoder options:(NSDictionary<NSString *, id> *)options {
    g_hash_table_new_full_fn hash_new = (g_hash_table_new_full_fn)[self glib:"g_hash_table_new_full"];
    g_hash_table_insert_fn hash_insert = (g_hash_table_insert_fn)[self glib:"g_hash_table_insert"];
    LFDGHashFunc str_hash = (LFDGHashFunc)[self glib:"g_str_hash"];
    LFDGEqualFunc str_equal = (LFDGEqualFunc)[self glib:"g_str_equal"];
    LFDGDestroyNotify g_free_ptr = (LFDGDestroyNotify)[self glib:"g_free"];
    g_strdup_fn strdup_fn = (g_strdup_fn)[self glib:"g_strdup"];
    g_variant_ref_sink_fn ref_sink = (g_variant_ref_sink_fn)[self glib:"g_variant_ref_sink"];
    g_variant_unref_fn variant_unref = (g_variant_unref_fn)[self glib:"g_variant_unref"];
    GHashTable *table = hash_new(str_hash, str_equal, g_free_ptr, (LFDGDestroyNotify)variant_unref);
    for (LFDGSList *entry = decoder->options; entry != NULL; entry = entry->next) {
        struct srd_decoder_option *option = (struct srd_decoder_option *)entry->data;
        if (option == NULL || option->id == NULL) {
            continue;
        }
        id value = options[LFDString(option->id)];
        if (value == nil) {
            continue;
        }
        GVariant *variant = [self variantForValue:value likeDefault:option->def];
        if (variant != NULL) {
            hash_insert(table, strdup_fn(option->id), ref_sink(variant));
        }
    }
    return table;
}

- (NSDictionary *)decodeWithDecoderID:(NSString *)decoderID
                             channels:(NSDictionary<NSString *, NSNumber *> *)channels
                              options:(NSDictionary<NSString *, id> *)options
                          visibleRows:(NSArray<NSString *> *)visibleRows
                                stack:(NSArray<NSDictionary *> *)stack
                         sampleRateHz:(unsigned long long)sampleRateHz
                              samples:(NSData *)samples
                             unitSize:(NSInteger)unitSize
                      annotationLimit:(NSInteger)annotationLimit
                                error:(NSError **)error {
    if (unitSize < 1 || unitSize > 2 || samples.length % (NSUInteger)unitSize != 0) {
        if (error != NULL) {
            *error = [self errorWithCode:4 message:@"The capture could not be decoded" details:@"Invalid sample unit size"];
        }
        return nil;
    }
    LFDDecodeStream *stream = [self openStreamWithDecoderID:decoderID channels:channels options:options visibleRows:visibleRows
                                                      stack:stack sampleRateHz:sampleRateHz unitSize:unitSize
                                            annotationLimit:annotationLimit error:error];
    NSArray<NSDictionary *> *annotations = [stream feedSamples:samples error:error];
    if (annotations == nil) {
        return nil;
    }
    return @{@"annotations": annotations, @"truncated": @(stream.truncated)};
}

- (LFDDecodeStream *)openStreamWithDecoderID:(NSString *)decoderID
                                    channels:(NSDictionary<NSString *, NSNumber *> *)channels
                                     options:(NSDictionary<NSString *, id> *)options
                                 visibleRows:(NSArray<NSString *> *)visibleRows
                                       stack:(NSArray<NSDictionary *> *)stack
                                sampleRateHz:(unsigned long long)sampleRateHz
                                    unitSize:(NSInteger)unitSize
                             annotationLimit:(NSInteger)annotationLimit
                                       error:(NSError **)error {
    if (![self ensureInitialized]) {
        if (error != NULL) {
            *error = [self errorWithCode:1 message:@"Protocol decoding is unavailable" details:_unavailableReason];
        }
        return nil;
    }

    srd_decoder_get_by_id_fn get_by_id = (srd_decoder_get_by_id_fn)[self srd:"srd_decoder_get_by_id"];
    srd_session_new_fn session_new = (srd_session_new_fn)[self srd:"srd_session_new"];
    srd_session_start_fn session_start = (srd_session_start_fn)[self srd:"srd_session_start"];
    srd_session_metadata_set_fn metadata_set = (srd_session_metadata_set_fn)[self srd:"srd_session_metadata_set"];
    srd_session_send_fn session_send = (srd_session_send_fn)[self srd:"srd_session_send"];
    srd_session_destroy_fn session_destroy = (srd_session_destroy_fn)[self srd:"srd_session_destroy"];
    srd_pd_output_callback_add_fn callback_add = (srd_pd_output_callback_add_fn)[self srd:"srd_pd_output_callback_add"];
    srd_inst_new_fn inst_new = (srd_inst_new_fn)[self srd:"srd_inst_new"];
    srd_inst_channel_set_all_fn channel_set_all = (srd_inst_channel_set_all_fn)[self srd:"srd_inst_channel_set_all"];
    srd_inst_stack_fn inst_stack = (srd_inst_stack_fn)[self srd:"srd_inst_stack"];
    srd_strerror_fn strerror_fn = (srd_strerror_fn)[self srd:"srd_strerror"];
    g_hash_table_new_full_fn hash_new = (g_hash_table_new_full_fn)[self glib:"g_hash_table_new_full"];
    g_hash_table_insert_fn hash_insert = (g_hash_table_insert_fn)[self glib:"g_hash_table_insert"];
    g_hash_table_destroy_fn hash_destroy = (g_hash_table_destroy_fn)[self glib:"g_hash_table_destroy"];
    LFDGHashFunc str_hash = (LFDGHashFunc)[self glib:"g_str_hash"];
    LFDGEqualFunc str_equal = (LFDGEqualFunc)[self glib:"g_str_equal"];
    LFDGDestroyNotify g_free_ptr = (LFDGDestroyNotify)[self glib:"g_free"];
    g_strdup_fn strdup_fn = (g_strdup_fn)[self glib:"g_strdup"];
    g_variant_new_int32_fn new_int32 = (g_variant_new_int32_fn)[self glib:"g_variant_new_int32"];
    g_variant_new_uint64_fn new_uint64 = (g_variant_new_uint64_fn)[self glib:"g_variant_new_uint64"];
    g_variant_ref_sink_fn ref_sink = (g_variant_ref_sink_fn)[self glib:"g_variant_ref_sink"];
    g_variant_unref_fn variant_unref = (g_variant_unref_fn)[self glib:"g_variant_unref"];
    if (get_by_id == NULL || session_new == NULL || session_start == NULL || metadata_set == NULL || session_send == NULL
        || session_destroy == NULL || callback_add == NULL || inst_new == NULL || channel_set_all == NULL
        || hash_new == NULL || hash_insert == NULL || hash_destroy == NULL || str_hash == NULL || str_equal == NULL
        || g_free_ptr == NULL || strdup_fn == NULL || new_int32 == NULL || new_uint64 == NULL || ref_sink == NULL || variant_unref == NULL) {
        if (error != NULL) {
            *error = [self errorWithCode:2 message:@"Protocol decoding is unavailable" details:@"A libsigrokdecode or glib symbol is missing"];
        }
        return nil;
    }

    struct srd_decoder *decoder = get_by_id(decoderID.UTF8String);
    if (decoder == NULL) {
        if (error != NULL) {
            *error = [self errorWithCode:3 message:@"This decoder is not available" details:[NSString stringWithFormat:@"Unknown decoder %@", decoderID]];
        }
        return nil;
    }
    if (unitSize < 1 || unitSize > 2) {
        if (error != NULL) {
            *error = [self errorWithCode:4 message:@"The capture could not be decoded" details:@"Invalid sample unit size"];
        }
        return nil;
    }

    // Decoders on top of this one, each reading the output of the one below it.
    std::vector<struct srd_decoder *> stackedDecoders;
    for (NSDictionary *entry in stack ?: @[]) {
        NSString *stackedID = entry[@"id"];
        struct srd_decoder *stacked = stackedID != nil ? get_by_id(stackedID.UTF8String) : NULL;
        if (stacked == NULL || inst_stack == NULL) {
            if (error != NULL) {
                *error = [self errorWithCode:3 message:@"This decoder is not available" details:[NSString stringWithFormat:@"Unknown stacked decoder %@", stackedID]];
            }
            return nil;
        }
        stackedDecoders.push_back(stacked);
    }

    NSMutableDictionary<NSString *, NSDictionary *> *tables = [NSMutableDictionary dictionary];
    tables[decoderID] = [self classTablesForDecoder:decoder];
    for (struct srd_decoder *stacked : stackedDecoders) {
        tables[LFDString(stacked->id)] = [self classTablesForDecoder:stacked];
    }

    GHashTable *optionTable = [self newOptionTableForDecoder:decoder options:options];
    std::vector<GHashTable *> stackedOptionTables;
    GHashTable *channelTable = hash_new(str_hash, str_equal, g_free_ptr, (LFDGDestroyNotify)variant_unref);
    struct srd_session *session = NULL;
    LFDDecodeContext *context = new LFDDecodeContext();
    // Everything above belongs to the stream once it opens; until then it is freed here.
    BOOL handedOver = NO;
    LFDScopeExit cleanup([&]() {
        LFDLogBuffer = nil;
        if (handedOver) {
            return;
        }
        if (session != NULL) {
            session_destroy(session);
        }
        hash_destroy(optionTable);
        for (GHashTable *table : stackedOptionTables) {
            hash_destroy(table);
        }
        hash_destroy(channelTable);
        delete context;
    });
    LFDLogBuffer = [NSMutableString string];

    NSInteger channelBits = unitSize * 8;
    for (NSString *channelID in channels) {
        NSInteger index = channels[channelID].integerValue;
        if (index < 0 || index >= channelBits) {
            if (error != NULL) {
                *error = [self errorWithCode:5 message:@"Choose channels that exist in this capture" details:[NSString stringWithFormat:@"%@ → %ld", channelID, (long)index]];
            }
            return nil;
        }
        hash_insert(channelTable, strdup_fn(channelID.UTF8String), ref_sink(new_int32((int32_t)index)));
    }

    int result = session_new(&session);
    if (result != SRD_OK || session == NULL) {
        if (error != NULL) {
            *error = [self errorWithCode:6 message:@"The capture could not be decoded" details:[NSString stringWithFormat:@"srd_session_new: %d", result]];
        }
        return nil;
    }
    struct srd_decoder_inst *instance = inst_new(session, decoderID.UTF8String, optionTable);
    if (instance == NULL) {
        if (error != NULL) {
            *error = [self errorWithCode:7 message:@"Check the decoder options" details:LFDLogBuffer.length > 0 ? [LFDLogBuffer copy] : @"srd_inst_new failed"];
        }
        return nil;
    }
    result = channel_set_all(instance, channelTable);
    if (result != SRD_OK) {
        if (error != NULL) {
            *error = [self errorWithCode:8 message:@"Choose a channel for every required signal" details:LFDLogBuffer.length > 0 ? [LFDLogBuffer copy] : @"srd_inst_channel_set_all failed"];
        }
        return nil;
    }

    struct srd_decoder_inst *below = instance;
    for (NSUInteger index = 0; index < stackedDecoders.size(); index++) {
        struct srd_decoder *stacked = stackedDecoders[index];
        NSDictionary *stackedOptions = [stack[index][@"options"] isKindOfClass:[NSDictionary class]] ? stack[index][@"options"] : @{};
        GHashTable *table = [self newOptionTableForDecoder:stacked options:stackedOptions];
        stackedOptionTables.push_back(table);
        struct srd_decoder_inst *above = inst_new(session, stacked->id, table);
        if (above == NULL || inst_stack(session, below, above) != SRD_OK) {
            if (error != NULL) {
                *error = [self errorWithCode:12 message:[NSString stringWithFormat:@"%@ cannot read this decoder's output", LFDString(stacked->name)]
                                     details:LFDLogBuffer.length > 0 ? [LFDLogBuffer copy] : @"srd_inst_stack failed"];
            }
            return nil;
        }
        below = above;
    }

    // The samplerate is applied to the instances that exist when it is set.
    metadata_set(session, SRD_CONF_SAMPLERATE, new_uint64(sampleRateHz));

    context->annotations = [NSMutableArray array];
    context->tables = tables;
    context->baseDecoderID = decoderID;
    context->visibleRows = visibleRows != nil ? [NSSet setWithArray:visibleRows] : nil;
    context->limit = MAX(annotationLimit, 1);
    context->count = 0;
    context->truncated = NO;
    callback_add(session, SRD_OUTPUT_ANN, LFDAnnotationCallback, context);

    result = session_start(session);
    if (result != SRD_OK) {
        if (error != NULL) {
            *error = [self errorWithCode:9 message:@"Check the decoder options" details:LFDLogBuffer.length > 0 ? [LFDLogBuffer copy] : @"srd_session_start failed"];
        }
        return nil;
    }

    LFDDecodeStream *stream = [[LFDDecodeStream alloc] init];
    stream->_bridge = self;
    stream->_session = session;
    stream->_context = context;
    stream->_optionTable = optionTable;
    stream->_stackedOptionTables = stackedOptionTables;
    stream->_channelTable = channelTable;
    stream->_unitSize = (uint64_t)unitSize;
    stream->_session_send = session_send;
    stream->_session_destroy = session_destroy;
    stream->_hash_destroy = hash_destroy;
    stream->_strerror = strerror_fn;
    handedOver = YES;
    return stream;
}

@end
