#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SigrokBridge : NSObject

@property (nonatomic, readonly) BOOL sigrokAvailable;
@property (nonatomic, readonly) BOOL sigrokdecodeAvailable;
@property (nonatomic, readonly) NSString *backendDescription;
@property (nonatomic, readonly, nullable) NSString *sigrokPath;
@property (nonatomic, readonly, nullable) NSString *sigrokdecodePath;

- (NSArray<NSDictionary *> *)scanDevices;
- (BOOL)validateDeviceWithID:(NSString *)deviceID
                      error:(NSError * _Nullable * _Nullable)error;
- (BOOL)startCaptureWithID:(NSString *)captureID
                  deviceID:(NSString *)deviceID
              sampleRateHz:(unsigned long long)sampleRateHz
              channelCount:(NSInteger)channelCount
                 limitMode:(NSString *)limitMode
                limitValue:(NSInteger)limitValue
               triggerKind:(NSString *)triggerKind
            triggerChannel:(NSInteger)triggerChannel
                     error:(NSError * _Nullable * _Nullable)error;
- (nullable NSDictionary *)pollCaptureWithID:(NSString *)captureID;
- (void)stopCaptureWithID:(NSString *)captureID;
- (void)cancelCaptureWithID:(NSString *)captureID;

@end

NS_ASSUME_NONNULL_END
