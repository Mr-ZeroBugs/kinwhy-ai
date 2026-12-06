#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KinWhyONNXRunner : NSObject

- (nullable instancetype)initWithModelPath:(NSString *)modelPath error:(NSError **)error;

- (BOOL)runPixelValues:(NSData *)float32CHW
          outSegLogits:(NSData * _Nullable * _Nonnull)outSeg
          outFoodLogit:(float *)outFood
                 error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
