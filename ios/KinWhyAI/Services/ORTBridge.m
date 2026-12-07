#import "ORTBridge.h"
#import <onnxruntime/onnxruntime_c_api.h>
#if __has_include(<onnxruntime/coreml_provider_factory.h>)
#import <onnxruntime/coreml_provider_factory.h>
#endif

static NSError *MakeORTError(const OrtApi *api, OrtStatus *status, NSString *fallback) {
    NSString *msg = fallback;
    if (status != NULL) {
        const char *raw = api->GetErrorMessage(status);
        if (raw != NULL) {
            msg = [NSString stringWithUTF8String:raw] ?: fallback;
        }
        api->ReleaseStatus(status);
    }
    return [NSError errorWithDomain:@"ai.kinwhy.onnx"
                               code:-1
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

@implementation KinWhyONNXRunner {
    const OrtApi *_api;
    OrtEnv *_env;
    OrtSession *_session;
}

- (nullable instancetype)initWithModelPath:(NSString *)modelPath error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    _api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (_api == NULL) {
        if (error) {
            *error = MakeORTError(_api, NULL, @"ONNX Runtime API unavailable");
        }
        return nil;
    }

    OrtStatus *status = _api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "kinwhy", &_env);
    if (status != NULL) {
        if (error) *error = MakeORTError(_api, status, @"Failed to create OrtEnv");
        return nil;
    }
    OrtStatus *telStatus = _api->DisableTelemetryEvents(_env);
    if (telStatus != NULL) {
        _api->ReleaseStatus(telStatus);
    }

    _session = [self createSessionAtPath:modelPath error:error];
    if (_session == NULL) {
        return nil;
    }

    return self;
}

- (nullable OrtSession *)createSessionAtPath:(NSString *)modelPath
                                       error:(NSError **)error {
    OrtSessionOptions *opts = NULL;
    OrtStatus *status = _api->CreateSessionOptions(&opts);
    if (status != NULL) {
        if (error) *error = MakeORTError(_api, status, @"CreateSessionOptions failed");
        return NULL;
    }

    (void)_api->SetIntraOpNumThreads(opts, 4);
    (void)_api->SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL);

#if __has_include(<onnxruntime/coreml_provider_factory.h>)
    OrtStatus *coremlStatus = OrtSessionOptionsAppendExecutionProvider_CoreML(
        opts,
        COREML_FLAG_ONLY_ENABLE_DEVICE_WITH_ANE | COREML_FLAG_ENABLE_ON_SUBGRAPH
    );
    if (coremlStatus != NULL) {
        _api->ReleaseStatus(coremlStatus);
    }
#endif

    OrtSession *session = NULL;
    status = _api->CreateSession(_env, modelPath.UTF8String, opts, &session);
    _api->ReleaseSessionOptions(opts);
    if (status != NULL) {
        if (error) *error = MakeORTError(_api, status, @"CreateSession failed");
        return NULL;
    }
    return session;
}

- (BOOL)runPixelValues:(NSData *)float32CHW
          outSegLogits:(NSData * _Nullable * _Nonnull)outSeg
          outFoodLogit:(float *)outFood
                 error:(NSError **)error {
    if (_session == NULL) {
        if (error) *error = MakeORTError(_api, NULL, @"ONNX session not initialized");
        return NO;
    }

    const size_t expectedBytes = 1 * 3 * 512 * 512 * sizeof(float);
    if (float32CHW.length != expectedBytes) {
        if (error) *error = MakeORTError(_api, NULL, @"Invalid input tensor byte length");
        return NO;
    }

    OrtMemoryInfo *memInfo = NULL;
    OrtStatus *status = _api->CreateMemoryInfo("Cpu", OrtArenaAllocator, 0, OrtMemTypeDefault, &memInfo);
    if (status != NULL) {
        if (error) *error = MakeORTError(_api, status, @"CreateMemoryInfo failed");
        return NO;
    }

    int64_t inputShape[4] = {1, 3, 512, 512};
    OrtValue *inputTensor = NULL;
    status = _api->CreateTensorWithDataAsOrtValue(
        memInfo,
        (void *)float32CHW.bytes,
        float32CHW.length,
        inputShape,
        4,
        ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,
        &inputTensor
    );
    _api->ReleaseMemoryInfo(memInfo);
    if (status != NULL) {
        if (error) *error = MakeORTError(_api, status, @"CreateTensorWithDataAsOrtValue failed");
        return NO;
    }

    const char *inputNames[1] = {"pixel_values"};
    const char *outputNames[2] = {"seg_logits", "food_logit"};
    OrtValue *outputs[2] = {NULL, NULL};

    status = _api->Run(
        _session,
        NULL,
        inputNames,
        (const OrtValue * const *)&inputTensor,
        1,
        outputNames,
        2,
        outputs
    );
    _api->ReleaseValue(inputTensor);

    if (status != NULL) {
        if (outputs[0]) _api->ReleaseValue(outputs[0]);
        if (outputs[1]) _api->ReleaseValue(outputs[1]);
        if (error) *error = MakeORTError(_api, status, @"ONNX Run failed");
        return NO;
    }

    float *segPtr = NULL;
    OrtTensorTypeAndShapeInfo *segInfo = NULL;
    size_t segCount = 0;
    status = _api->GetTensorTypeAndShape(outputs[0], &segInfo);
    if (status == NULL) {
        status = _api->GetTensorShapeElementCount(segInfo, &segCount);
    }
    if (segInfo != NULL) {
        _api->ReleaseTensorTypeAndShapeInfo(segInfo);
    }
    if (status == NULL) {
        status = _api->GetTensorMutableData(outputs[0], (void **)&segPtr);
    }

    float *foodPtr = NULL;
    if (status == NULL) {
        status = _api->GetTensorMutableData(outputs[1], (void **)&foodPtr);
    }

    if (status != NULL || segPtr == NULL || foodPtr == NULL || segCount == 0) {
        _api->ReleaseValue(outputs[0]);
        _api->ReleaseValue(outputs[1]);
        if (error) *error = MakeORTError(_api, status, @"Failed to read ONNX output tensors");
        return NO;
    }

    *outSeg = [NSData dataWithBytes:segPtr length:segCount * sizeof(float)];
    *outFood = foodPtr[0];

    _api->ReleaseValue(outputs[0]);
    _api->ReleaseValue(outputs[1]);
    return YES;
}

- (void)dealloc {
    if (_session != NULL) {
        _api->ReleaseSession(_session);
        _session = NULL;
    }
    if (_env != NULL) {
        _api->ReleaseEnv(_env);
        _env = NULL;
    }
}

@end
