// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>

#include <algorithm>
#include <mutex>
#include "core/frontend/camera/factory.h"
#include "core/hle/service/cam/cam.h"

@interface LPCameraCapture : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property(atomic, strong) CIImage* frame;
@end

@implementation LPCameraCapture
- (void)captureOutput:(AVCaptureOutput*)output
    didOutputSampleBuffer:(CMSampleBufferRef)sample
           fromConnection:(AVCaptureConnection*)connection {
    CVImageBufferRef pixels = CMSampleBufferGetImageBuffer(sample);
    if (pixels) {
        self.frame = [CIImage imageWithCVPixelBuffer:pixels];
    }
}
@end

namespace {
using namespace Service::CAM;

class IOSCamera final : public Camera::CameraInterface {
public:
    IOSCamera(const std::string& config, Flip flip, bool live)
        : config(config), live(live), base_flip(static_cast<unsigned>(flip)),
          context([CIContext contextWithOptions:nil]) {}

    ~IOSCamera() override {
        StopCapture();
    }

    void StartCapture() override {
        if (!live) {
            still = [CIImage
                imageWithContentsOfURL:[NSURL
                                           fileURLWithPath:[NSString
                                                               stringWithUTF8String:config.c_str()]]
                               options:@{
                                   kCIImageApplyOrientationProperty : @YES
                               }];
            return;
        }
        if (session || [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] !=
                           AVAuthorizationStatusAuthorized) {
            return;
        }
        const auto position =
            config == "front" ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack;
        AVCaptureDevice* device =
            [AVCaptureDevice defaultDeviceWithDeviceType:AVCaptureDeviceTypeBuiltInWideAngleCamera
                                               mediaType:AVMediaTypeVideo
                                                position:position];
        AVCaptureDeviceInput* input =
            device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:nil] : nil;
        if (!input) {
            return;
        }
        auto capture = [AVCaptureSession new];
        if ([capture canSetSessionPreset:AVCaptureSessionPreset640x480]) {
            capture.sessionPreset = AVCaptureSessionPreset640x480;
        }
        auto output = [AVCaptureVideoDataOutput new];
        if (![capture canAddInput:input] || ![capture canAddOutput:output]) {
            return;
        }
        delegate = [LPCameraCapture new];
        auto queue =
            dispatch_queue_create("io.github.lollipopflac.lollipop.camera", DISPATCH_QUEUE_SERIAL);
        output.alwaysDiscardsLateVideoFrames = YES;
        [output setSampleBufferDelegate:delegate queue:queue];
        [capture addInput:input];
        [capture addOutput:output];
        session = capture;
        [capture startRunning];
    }

    void StopCapture() override {
        [session stopRunning];
        session = nil;
        delegate = nil;
        still = nil;
    }

    void SetResolution(const Resolution& value) override {
        resolution = value;
    }
    void SetFlip(Flip value) override {
        game_flip = static_cast<unsigned>(value);
    }
    void SetEffect(Effect) override {}
    void SetFormat(OutputFormat value) override {
        format = value;
    }
    void SetFrameRate(FrameRate) override {}
    bool IsPreviewAvailable() override {
        return live ? delegate.frame != nil : still != nil;
    }

    std::vector<u16> ReceiveFrame() override {
        const size_t width = resolution.width;
        const size_t height = resolution.height;
        const bool rgb = format == OutputFormat::RGB565;
        std::vector<u16> frame(width * height, rgb ? 0 : 0x8000);
        CIImage* image = live ? delegate.frame : still;
        if (!image || frame.empty()) {
            return frame;
        }
        CGRect extent = image.extent;
        image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(-extent.origin.x,
                                                                                 -extent.origin.y)];
        image = [image
            imageByApplyingTransform:CGAffineTransformMakeScale(width / extent.size.width,
                                                                height / extent.size.height)];
        std::vector<u8> bgra(width * height * 4);
        CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
        [context render:image
               toBitmap:bgra.data()
               rowBytes:width * 4
                 bounds:CGRectMake(0, 0, width, height)
                 format:kCIFormatBGRA8
             colorSpace:colors];
        CGColorSpaceRelease(colors);

        const unsigned flip = base_flip ^ game_flip;
        for (size_t y = 0; y < height; ++y) {
            const size_t source_y = flip & 2 ? y : height - y - 1;
            for (size_t x = 0; x < width; ++x) {
                const size_t source_x = flip & 1 ? width - x - 1 : x;
                const u8* pixel = bgra.data() + (source_y * width + source_x) * 4;
                const int b = pixel[0], g = pixel[1], r = pixel[2];
                if (rgb) {
                    frame[y * width + x] = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3);
                } else {
                    const int luma = (77 * r + 150 * g + 29 * b) >> 8;
                    const int chroma = (x & 1) ? ((128 * r - 107 * g - 21 * b) >> 8)
                                               : ((-43 * r - 85 * g + 128 * b) >> 8);
                    frame[y * width + x] = luma | (std::clamp(chroma + 128, 0, 255) << 8);
                }
            }
        }
        return frame;
    }

private:
    std::string config;
    bool live;
    unsigned base_flip;
    unsigned game_flip = 0;
    Resolution resolution{};
    OutputFormat format = OutputFormat::YUV422;
    CIContext* context;
    CIImage* still;
    AVCaptureSession* session;
    LPCameraCapture* delegate;
};

class IOSCameraFactory final : public Camera::CameraFactory {
public:
    explicit IOSCameraFactory(bool live) : live(live) {}
    std::unique_ptr<Camera::CameraInterface> Create(const std::string& config,
                                                    const Flip& flip) override {
        return std::make_unique<IOSCamera>(config, flip, live);
    }

private:
    bool live;
};
} // namespace

void RegisterIOSCameras() {
    static std::once_flag once;
    std::call_once(once, [] {
        Camera::RegisterFactory("image", std::make_unique<IOSCameraFactory>(false));
        Camera::RegisterFactory("ios_camera", std::make_unique<IOSCameraFactory>(true));
    });
}
