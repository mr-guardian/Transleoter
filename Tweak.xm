#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSString *const kTargetLangDefaultsKey = @"OCRTranslator_TargetLang";

static NSArray<NSString *> *supportedTargetLanguages(void) {
    return @[@"tr", @"en", @"de", @"ru", @"es", @"fr", @"ar"];
}

static NSString *currentTargetLanguage(void) {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kTargetLangDefaultsKey];
    if (saved.length > 0) return saved;
    return @"tr";
}

static NSString *cycleTargetLanguage(void) {
    NSArray<NSString *> *langs = supportedTargetLanguages();
    NSString *curr = currentTargetLanguage();
    NSUInteger idx = [langs indexOfObject:curr];
    NSUInteger nextIdx = (idx == NSNotFound) ? 0 : (idx + 1) % langs.count;
    NSString *nextLang = langs[nextIdx];
    [[NSUserDefaults standardUserDefaults] setObject:nextLang forKey:kTargetLangDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    return nextLang;
}

static NSString *strictURLEncode(NSString *input) {
    if (!input) return @"";
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._~"];
    return [input stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

// MARK: - Translation Service (Primary + Fallback)

static void translateWithFallback(NSString *text, NSString *targetLang, void (^completion)(NSString *translated, NSString *detectedLang, NSString *errorMsg)) {
    NSString *trimmed = text.length > 1800 ? [text substringToIndex:1800] : text;
    NSString *encoded = strictURLEncode(trimmed);
    NSString *urlStr = [NSString stringWithFormat:@"https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=auto&tl=%@&q=%@", targetLang, encoded];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(nil, nil, @"Geçersiz çeviri isteği.");
        return;
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" forHTTPHeaderField:@"User-Agent"];

    NSURLSessionDataTask *task = [session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            completion(nil, nil, @"İnternet bağlantısı veya çeviri sunucusu hatası.");
            return;
        }
        NSError *jsonErr = nil;
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
        if (jsonErr || ![json isKindOfClass:[NSArray class]]) {
            completion(nil, nil, @"Çeviri yanıtı okunamadı.");
            return;
        }

        NSArray *arr = (NSArray *)json;
        if (arr.count > 0) {
            if ([arr[0] isKindOfClass:[NSArray class]]) {
                NSArray *inner = (NSArray *)arr[0];
                NSString *res = (inner.count > 0 && [inner[0] isKindOfClass:[NSString class]]) ? inner[0] : nil;
                NSString *src = (inner.count > 1 && [inner[1] isKindOfClass:[NSString class]]) ? inner[1] : @"auto";
                if (res.length > 0) {
                    completion(res, src, nil);
                    return;
                }
            } else if ([arr[0] isKindOfClass:[NSString class]]) {
                completion((NSString *)arr[0], @"auto", nil);
                return;
            }
        }
        completion(nil, nil, @"Çeviri sonucu boş döndü.");
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

static void translateText(NSString *text, NSString *targetLang, void (^completion)(NSString *translated, NSString *detectedLang, NSString *errorMsg)) {
    if (text.length == 0) {
        completion(nil, nil, @"Çevrilecek metin bulunamadı.");
        return;
    }

    NSString *trimmed = text.length > 1800 ? [text substringToIndex:1800] : text;
    NSString *encoded = strictURLEncode(trimmed);
    NSString *urlStr = [NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=%@&dt=t&q=%@", targetLang, encoded];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        translateWithFallback(text, targetLang, completion);
        return;
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" forHTTPHeaderField:@"User-Agent"];

    NSURLSessionDataTask *task = [session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            translateWithFallback(text, targetLang, completion);
            return;
        }

        NSError *jsonErr = nil;
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
        if (jsonErr || ![json isKindOfClass:[NSArray class]]) {
            translateWithFallback(text, targetLang, completion);
            return;
        }

        NSArray *root = (NSArray *)json;
        if (root.count == 0 || ![root[0] isKindOfClass:[NSArray class]]) {
            translateWithFallback(text, targetLang, completion);
            return;
        }

        NSMutableString *result = [NSMutableString string];
        for (id segment in (NSArray *)root[0]) {
            if ([segment isKindOfClass:[NSArray class]]) {
                NSArray *segArr = (NSArray *)segment;
                if (segArr.count > 0 && [segArr[0] isKindOfClass:[NSString class]]) {
                    [result appendString:(NSString *)segArr[0]];
                }
            }
        }

        NSString *detected = @"auto";
        if (root.count > 2 && [root[2] isKindOfClass:[NSString class]]) {
            detected = (NSString *)root[2];
        }

        if (result.length > 0) {
            completion(result, detected, nil);
        } else {
            translateWithFallback(text, targetLang, completion);
        }
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

// MARK: - Apple Vision OCR

static void recognizeTextFromCGImage(CGImageRef cgImage, void (^completion)(NSString *recognizedText, NSError *error)) {
    if (!cgImage) {
        completion(nil, nil);
        return;
    }

    CGImageRetain(cgImage);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block BOOL didComplete = NO;
        void (^finishOnce)(NSString *, NSError *) = ^(NSString *text, NSError *err) {
            if (didComplete) return;
            didComplete = YES;
            completion(text, err);
        };

        VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:^(VNRequest *req, NSError *err) {
            if (err || req.results.count == 0) {
                finishOnce(nil, err);
                return;
            }

            NSMutableArray<VNRecognizedTextObservation *> *obsList = [NSMutableArray array];
            for (id item in req.results) {
                if ([item isKindOfClass:[VNRecognizedTextObservation class]]) {
                    [obsList addObject:(VNRecognizedTextObservation *)item];
                }
            }

            NSArray<VNRecognizedTextObservation *> *sorted = [obsList sortedArrayUsingComparator:^NSComparisonResult(VNRecognizedTextObservation *a, VNRecognizedTextObservation *b) {
                CGFloat ay = a.boundingBox.origin.y + a.boundingBox.size.height * 0.5;
                CGFloat by = b.boundingBox.origin.y + b.boundingBox.size.height * 0.5;
                CGFloat threshold = MAX(a.boundingBox.size.height, b.boundingBox.size.height) * 0.5;
                if (fabs((double)(ay - by)) < (double)threshold) {
                    if (a.boundingBox.origin.x < b.boundingBox.origin.x) return NSOrderedAscending;
                    if (a.boundingBox.origin.x > b.boundingBox.origin.x) return NSOrderedDescending;
                    return NSOrderedSame;
                }
                if (ay > by) return NSOrderedAscending;
                if (ay < by) return NSOrderedDescending;
                return NSOrderedSame;
            }];

            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            for (VNRecognizedTextObservation *obs in sorted) {
                VNRecognizedText *candidate = [obs topCandidates:1].firstObject;
                if (candidate.string.length > 0) {
                    [lines addObject:candidate.string];
                }
            }

            NSString *joined = [lines componentsJoinedByString:@"\n"];
            finishOnce(joined, nil);
        }];

        request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        request.usesLanguageCorrection = YES;
        if (@available(iOS 16.0, *)) {
            if ([request respondsToSelector:@selector(setAutomaticallyDetectsLanguage:)]) {
                request.automaticallyDetectsLanguage = YES;
            }
        }

        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImage options:@{}];
        NSError *performErr = nil;
        [handler performRequests:@[request] error:&performErr];
        CGImageRelease(cgImage);

        if (performErr) {
            finishOnce(nil, performErr);
        }
    });
}

// MARK: - Pass-Through Overlay Window

@class OCROverlayWindow;
static OCROverlayWindow *gOverlayWindow = nil;

@interface OCROverlayWindow : UIWindow
@property (nonatomic, assign) BOOL modalActive;
@end

@implementation OCROverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (self.modalActive) {
        return hitView;
    }
    if (hitView == self || hitView == self.rootViewController.view) {
        return nil;
    }
    return hitView;
}

@end

// MARK: - Overlay View Controller

@interface OCROverlayViewController : UIViewController
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, strong) UIView *selectionContainer;
@property (nonatomic, strong) UIImageView *frozenImageView;
@property (nonatomic, strong) UIView *selectionCanvas;
@property (nonatomic, strong) CAShapeLayer *dimLayer;
@property (nonatomic, strong) UIView *selectionBoxView;
@property (nonatomic, strong) UIView *topBarView;
@property (nonatomic, strong) UIButton *langButton;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIView *resultBackdrop;
@property (nonatomic, strong) UIView *resultCard;
@property (nonatomic, strong) UILabel *resultHeaderLabel;
@property (nonatomic, strong) UITextView *resultTextView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *actionCopyButton;
@property (nonatomic, strong) UIImage *capturedScreenshot;
@property (nonatomic, assign) CGPoint dragStartPoint;
@property (nonatomic, copy) NSString *lastTranslatedText;
@end

@implementation OCROverlayViewController

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    [self setupFloatingButton];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.floatingButton) {
        [self clampFloatingButtonToBounds];
    }
    if (self.selectionContainer && !self.selectionContainer.hidden) {
        self.selectionContainer.frame = self.view.bounds;
        self.frozenImageView.frame = self.view.bounds;
        self.selectionCanvas.frame = self.view.bounds;
        self.dimLayer.frame = self.view.bounds;
    }
}

- (void)setupFloatingButton {
    CGFloat btnSize = 46.0;
    CGFloat startX = self.view.bounds.size.width - btnSize - 14.0;
    CGFloat startY = 200.0;

    self.floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.floatingButton.frame = CGRectMake(startX, startY, btnSize, btnSize);
    self.floatingButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.48 blue:0.95 alpha:0.86];
    [self.floatingButton setTitle:@"Çev" forState:UIControlStateNormal];
    [self.floatingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.floatingButton.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    self.floatingButton.layer.cornerRadius = btnSize / 2.0;
    self.floatingButton.layer.borderWidth = 1.5;
    self.floatingButton.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.55].CGColor;
    self.floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.floatingButton.layer.shadowOpacity = 0.35;
    self.floatingButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.floatingButton.layer.shadowRadius = 6.0;

    [self.floatingButton addTarget:self action:@selector(floatingButtonTapped) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [self.floatingButton addGestureRecognizer:pan];

    [self.view addSubview:self.floatingButton];
}

- (void)clampFloatingButtonToBounds {
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat halfW = self.floatingButton.bounds.size.width * 0.5;
    CGFloat halfH = self.floatingButton.bounds.size.height * 0.5;
    CGFloat minX = safe.left + halfW + 6.0;
    CGFloat maxX = self.view.bounds.size.width - safe.right - halfW - 6.0;
    CGFloat minY = safe.top + halfH + 6.0;
    CGFloat maxY = self.view.bounds.size.height - safe.bottom - halfH - 6.0;

    CGPoint c = self.floatingButton.center;
    if (maxX > minX) c.x = MIN(MAX(c.x, minX), maxX);
    if (maxY > minY) c.y = MIN(MAX(c.y, minY), maxY);
    self.floatingButton.center = c;
}

- (void)handleButtonPan:(UIPanGestureRecognizer *)pan {
    CGPoint t = [pan translationInView:self.view];
    self.floatingButton.center = CGPointMake(self.floatingButton.center.x + t.x, self.floatingButton.center.y + t.y);
    [pan setTranslation:CGPointZero inView:self.view];
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.2 animations:^{
            [self clampFloatingButtonToBounds];
        }];
    }
}

// MARK: - Screen Capture

- (UIImage *)captureAppScreen {
    UIWindowScene *targetScene = self.view.window.windowScene;
    NSMutableArray<UIWindow *> *windowsToCapture = [NSMutableArray array];

    if (targetScene) {
        for (UIWindow *w in targetScene.windows) {
            if (w == gOverlayWindow || w.hidden || w.alpha < 0.01) continue;
            [windowsToCapture addObject:w];
        }
    } else {
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)s).windows) {
                    if (w == gOverlayWindow || w.hidden || w.alpha < 0.01) continue;
                    [windowsToCapture addObject:w];
                }
            }
        }
    }

    [windowsToCapture sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
        if (a.windowLevel < b.windowLevel) return NSOrderedAscending;
        if (a.windowLevel > b.windowLevel) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    CGSize captureSize = self.view.bounds.size;
    if (captureSize.width < 1 || captureSize.height < 1) return nil;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = MIN([UIScreen mainScreen].scale, 2.0);
    fmt.opaque = YES;

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:captureSize format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor blackColor] setFill];
        [ctx fillRect:CGRectMake(0, 0, captureSize.width, captureSize.height)];
        for (UIWindow *w in windowsToCapture) {
            [w drawViewHierarchyInRect:w.frame afterScreenUpdates:NO];
        }
    }];
}

// MARK: - Selection Mode

- (void)floatingButtonTapped {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];

    UIImage *snapshot = [self captureAppScreen];
    if (!snapshot) return;

    self.capturedScreenshot = snapshot;
    [self showSelectionOverlay];
}

- (void)showSelectionOverlay {
    gOverlayWindow.modalActive = YES;
    self.floatingButton.hidden = YES;

    [self.selectionContainer removeFromSuperview];
    [self.resultBackdrop removeFromSuperview];

    self.selectionContainer = [[UIView alloc] initWithFrame:self.view.bounds];
    self.selectionContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.selectionContainer];

    self.frozenImageView = [[UIImageView alloc] initWithFrame:self.selectionContainer.bounds];
    self.frozenImageView.image = self.capturedScreenshot;
    self.frozenImageView.contentMode = UIViewContentModeScaleToFill;
    [self.selectionContainer addSubview:self.frozenImageView];

    self.selectionCanvas = [[UIView alloc] initWithFrame:self.selectionContainer.bounds];
    self.selectionCanvas.backgroundColor = [UIColor clearColor];
    [self.selectionContainer addSubview:self.selectionCanvas];

    self.dimLayer = [CAShapeLayer layer];
    self.dimLayer.frame = self.selectionCanvas.bounds;
    self.dimLayer.fillRule = kCAFillRuleEvenOdd;
    self.dimLayer.fillColor = [[UIColor blackColor] colorWithAlphaComponent:0.45].CGColor;
    [self.selectionCanvas.layer addSublayer:self.dimLayer];
    [self updateDimCutoutRect:CGRectZero];

    self.selectionBoxView = [[UIView alloc] initWithFrame:CGRectZero];
    self.selectionBoxView.backgroundColor = [UIColor clearColor];
    self.selectionBoxView.layer.borderColor = [UIColor colorWithRed:0.20 green:0.78 blue:1.0 alpha:1.0].CGColor;
    self.selectionBoxView.layer.borderWidth = 2.0;
    self.selectionBoxView.layer.cornerRadius = 6.0;
    self.selectionBoxView.hidden = YES;
    [self.selectionCanvas addSubview:self.selectionBoxView];

    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleSelectionDrag:)];
    [self.selectionCanvas addGestureRecognizer:drag];

    CGFloat topY = MAX(self.view.safeAreaInsets.top, 20.0) + 8.0;
    CGFloat barWidth = MIN(self.view.bounds.size.width - 24.0, 360.0);
    self.topBarView = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - barWidth) * 0.5, topY, barWidth, 44.0)];
    self.topBarView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    self.topBarView.layer.cornerRadius = 22.0;
    self.topBarView.layer.borderWidth = 1.0;
    self.topBarView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.2].CGColor;
    [self.selectionContainer addSubview:self.topBarView];

    UIButton *fullBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    fullBtn.frame = CGRectMake(8, 4, 128, 36);
    [fullBtn setTitle:@"Tüm Ekran" forState:UIControlStateNormal];
    [fullBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    fullBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    fullBtn.backgroundColor = [UIColor colorWithRed:0.10 green:0.48 blue:0.95 alpha:0.9];
    fullBtn.layer.cornerRadius = 18.0;
    [fullBtn addTarget:self action:@selector(translateFullScreenTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topBarView addSubview:fullBtn];

    self.langButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.langButton.frame = CGRectMake(144, 4, 92, 36);
    [self.langButton setTitle:[NSString stringWithFormat:@"→ %@", currentTargetLanguage().uppercaseString] forState:UIControlStateNormal];
    [self.langButton setTitleColor:[UIColor colorWithRed:0.45 green:0.85 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
    self.langButton.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    self.langButton.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.12];
    self.langButton.layer.cornerRadius = 18.0;
    [self.langButton addTarget:self action:@selector(cycleLanguageTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topBarView addSubview:self.langButton];

    UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelBtn.frame = CGRectMake(barWidth - 76, 4, 68, 36);
    [cancelBtn setTitle:@"İptal" forState:UIControlStateNormal];
    [cancelBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    cancelBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [cancelBtn addTarget:self action:@selector(dismissAllOverlays) forControlEvents:UIControlEventTouchUpInside];
    [self.topBarView addSubview:cancelBtn];

    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, CGRectGetMaxY(self.topBarView.frame) + 10.0, self.view.bounds.size.width - 48, 28)];
    self.hintLabel.text = @"Çevirmek istediğin yazının üzerini parmağınla çiz";
    self.hintLabel.textColor = [UIColor whiteColor];
    self.hintLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.layer.shadowColor = [UIColor blackColor].CGColor;
    self.hintLabel.layer.shadowOpacity = 0.8;
    self.hintLabel.layer.shadowRadius = 3.0;
    self.hintLabel.layer.shadowOffset = CGSizeZero;
    [self.selectionContainer addSubview:self.hintLabel];
}

- (void)updateDimCutoutRect:(CGRect)rect {
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:self.dimLayer.bounds];
    if (!CGRectIsEmpty(rect)) {
        UIBezierPath *hole = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:6.0];
        [path appendPath:hole];
    }
    self.dimLayer.path = path.CGPath;
}

- (void)handleSelectionDrag:(UIPanGestureRecognizer *)pan {
    CGPoint pt = [pan locationInView:self.selectionCanvas];

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.dragStartPoint = pt;
        self.selectionBoxView.hidden = NO;
        self.selectionBoxView.frame = CGRectMake(pt.x, pt.y, 0, 0);
        self.hintLabel.hidden = YES;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGRect rect = CGRectMake(MIN(self.dragStartPoint.x, pt.x),
                                 MIN(self.dragStartPoint.y, pt.y),
                                 fabs((double)(pt.x - self.dragStartPoint.x)),
                                 fabs((double)(pt.y - self.dragStartPoint.y)));
        self.selectionBoxView.frame = rect;
        [self updateDimCutoutRect:rect];
    } else if (pan.state == UIGestureRecognizerStateEnded) {
        CGRect rect = self.selectionBoxView.frame;
        if (rect.size.width < 18.0 || rect.size.height < 14.0) {
            self.selectionBoxView.hidden = YES;
            [self updateDimCutoutRect:CGRectZero];
            self.hintLabel.hidden = NO;
            return;
        }
        [self processRegionInPoints:rect];
    }
}

- (void)cycleLanguageTapped {
    NSString *next = cycleTargetLanguage();
    [self.langButton setTitle:[NSString stringWithFormat:@"→ %@", next.uppercaseString] forState:UIControlStateNormal];
}

- (void)translateFullScreenTapped {
    [self processRegionInPoints:self.selectionCanvas.bounds];
}

// MARK: - Crop + OCR + Translate Pipeline

- (void)processRegionInPoints:(CGRect)pointRect {
    CGImageRef fullCG = self.capturedScreenshot.CGImage;
    if (!fullCG) {
        [self dismissAllOverlays];
        return;
    }

    CGFloat scaleX = (CGFloat)CGImageGetWidth(fullCG) / MAX(self.selectionCanvas.bounds.size.width, 1.0);
    CGFloat scaleY = (CGFloat)CGImageGetHeight(fullCG) / MAX(self.selectionCanvas.bounds.size.height, 1.0);

    CGRect pixelRect = CGRectMake(pointRect.origin.x * scaleX,
                                  pointRect.origin.y * scaleY,
                                  pointRect.size.width * scaleX,
                                  pointRect.size.height * scaleY);
    CGRect imgBounds = CGRectMake(0, 0, (CGFloat)CGImageGetWidth(fullCG), (CGFloat)CGImageGetHeight(fullCG));
    pixelRect = CGRectIntersection(pixelRect, imgBounds);

    if (CGRectIsEmpty(pixelRect) || pixelRect.size.width < 4 || pixelRect.size.height < 4) {
        [self dismissAllOverlays];
        return;
    }

    CGImageRef croppedCG = CGImageCreateWithImageInRect(fullCG, pixelRect);
    if (!croppedCG) {
        [self dismissAllOverlays];
        return;
    }

    [self showLoadingCard];
    NSString *targetLang = currentTargetLanguage();
    __weak typeof(self) weakSelf = self;

    recognizeTextFromCGImage(croppedCG, ^(NSString *recognizedText, NSError *ocrError) {
        if (!recognizedText || recognizedText.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf showResultWithHeader:@"Metin Bulunamadı"
                                          body:@"Seçilen alanda okunabilir yazı tespit edilemedi. Yazıyı daha net kapsayacak şekilde tekrar deneyin."
                                    translated:nil];
            });
            return;
        }

        translateText(recognizedText, targetLang, ^(NSString *translated, NSString *detectedLang, NSString *errorMsg) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (translated.length > 0) {
                    NSString *header = [NSString stringWithFormat:@"%@ → %@",
                                        (detectedLang.length > 0 ? detectedLang.uppercaseString : @"AUTO"),
                                        targetLang.uppercaseString];
                    NSString *body = [NSString stringWithFormat:@"%@\n\n— Orijinal —\n%@", translated, recognizedText];
                    [weakSelf showResultWithHeader:header body:body translated:translated];
                } else {
                    NSString *body = [NSString stringWithFormat:@"%@\n\n— Okunan Metin —\n%@",
                                      (errorMsg ?: @"Çeviri yapılamadı."), recognizedText];
                    [weakSelf showResultWithHeader:@"Çeviri Hatası" body:body translated:recognizedText];
                }
            });
        });
    });

    // recognizeTextFromCGImage kendi içinde senkron retain yaptığı için burada güvenle serbest bırakılır
    CGImageRelease(croppedCG);
}

// MARK: - Result Card UI

- (void)showLoadingCard {
    self.topBarView.hidden = YES;
    self.hintLabel.hidden = YES;

    [self.resultBackdrop removeFromSuperview];
    self.resultBackdrop = [[UIView alloc] initWithFrame:self.view.bounds];
    self.resultBackdrop.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    [self.view addSubview:self.resultBackdrop];

    UITapGestureRecognizer *tapOut = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped:)];
    [self.resultBackdrop addGestureRecognizer:tapOut];

    CGFloat cardW = MIN(self.view.bounds.size.width - 32.0, 380.0);
    CGFloat cardH = MIN(self.view.bounds.size.height * 0.45, 320.0);
    self.resultCard = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - cardW) * 0.5,
                                                               (self.view.bounds.size.height - cardH) * 0.5,
                                                               cardW, cardH)];
    self.resultCard.backgroundColor = [UIColor colorWithRed:0.11 green:0.12 blue:0.15 alpha:0.96];
    self.resultCard.layer.cornerRadius = 18.0;
    self.resultCard.layer.borderWidth = 1.0;
    self.resultCard.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
    self.resultCard.layer.shadowColor = [UIColor blackColor].CGColor;
    self.resultCard.layer.shadowOpacity = 0.5;
    self.resultCard.layer.shadowRadius = 14.0;
    [self.resultBackdrop addSubview:self.resultCard];

    self.resultHeaderLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 14, cardW - 96, 26)];
    self.resultHeaderLabel.text = @"Çevriliyor...";
    self.resultHeaderLabel.textColor = [UIColor colorWithRed:0.45 green:0.85 blue:1.0 alpha:1.0];
    self.resultHeaderLabel.font = [UIFont boldSystemFontOfSize:14.0];
    [self.resultCard addSubview:self.resultHeaderLabel];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 76, 10, 64, 32);
    [closeBtn setTitle:@"Kapat" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [closeBtn addTarget:self action:@selector(dismissAllOverlays) forControlEvents:UIControlEventTouchUpInside];
    [self.resultCard addSubview:closeBtn];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.color = [UIColor whiteColor];
    self.spinner.center = CGPointMake(cardW * 0.5, cardH * 0.5);
    [self.spinner startAnimating];
    [self.resultCard addSubview:self.spinner];

    self.resultTextView = [[UITextView alloc] initWithFrame:CGRectMake(14, 48, cardW - 28, cardH - 106)];
    self.resultTextView.backgroundColor = [UIColor clearColor];
    self.resultTextView.textColor = [UIColor whiteColor];
    self.resultTextView.font = [UIFont systemFontOfSize:15.5];
    self.resultTextView.editable = NO;
    self.resultTextView.selectable = YES;
    self.resultTextView.hidden = YES;
    [self.resultCard addSubview:self.resultTextView];

    self.actionCopyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.actionCopyButton.frame = CGRectMake(16, cardH - 50, cardW - 32, 38);
    [self.actionCopyButton setTitle:@"Çeviriyi Kopyala" forState:UIControlStateNormal];
    [self.actionCopyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.actionCopyButton.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    self.actionCopyButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.48 blue:0.95 alpha:1.0];
    self.actionCopyButton.layer.cornerRadius = 10.0;
    self.actionCopyButton.hidden = YES;
    [self.actionCopyButton addTarget:self action:@selector(handleCopyTranslationTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.resultCard addSubview:self.actionCopyButton];
}

- (void)showResultWithHeader:(NSString *)header body:(NSString *)body translated:(NSString *)translated {
    [self.spinner stopAnimating];
    self.spinner.hidden = YES;
    self.resultHeaderLabel.text = header;
    self.resultTextView.text = body;
    self.resultTextView.hidden = NO;
    self.lastTranslatedText = translated;
    self.actionCopyButton.hidden = (translated.length == 0);
}

- (void)handleCopyTranslationTapped {
    if (self.lastTranslatedText.length == 0) return;
    [UIPasteboard generalPasteboard].string = self.lastTranslatedText;
    [self.actionCopyButton setTitle:@"Kopyalandı ✓" forState:UIControlStateNormal];
    self.actionCopyButton.backgroundColor = [UIColor systemGreenColor];
}

- (void)backdropTapped:(UITapGestureRecognizer *)tap {
    CGPoint pt = [tap locationInView:self.resultBackdrop];
    if (!CGRectContainsPoint(self.resultCard.frame, pt)) {
        [self dismissAllOverlays];
    }
}

- (void)dismissAllOverlays {
    [self.selectionContainer removeFromSuperview];
    self.selectionContainer = nil;
    [self.resultBackdrop removeFromSuperview];
    self.resultBackdrop = nil;
    self.capturedScreenshot = nil;
    self.floatingButton.hidden = NO;
    gOverlayWindow.modalActive = NO;
}

@end

// MARK: - Setup & Injection Entry Point

static void setupOverlayIfNeeded(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gOverlayWindow) {
            gOverlayWindow.hidden = NO;
            return;
        }

        UIWindowScene *activeScene = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                if (ws.activationState == UISceneActivationStateForegroundActive) {
                    activeScene = ws;
                    break;
                }
                if (!activeScene) activeScene = ws;
            }
        }

        if (activeScene) {
            gOverlayWindow = [[OCROverlayWindow alloc] initWithWindowScene:activeScene];
        } else {
            gOverlayWindow = [[OCROverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        }

        gOverlayWindow.windowLevel = UIWindowLevelAlert + 100.0;
        gOverlayWindow.backgroundColor = [UIColor clearColor];
        gOverlayWindow.rootViewController = [[OCROverlayViewController alloc] init];
        gOverlayWindow.hidden = NO;
    });
}

%ctor {
    NSLog(@"[OCRTranslator] Yüklendi.");
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        setupOverlayIfNeeded();
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        setupOverlayIfNeeded();
    });
}
