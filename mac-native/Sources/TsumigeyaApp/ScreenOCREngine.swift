// macOS 本地屏幕区域捕获（ScreenCaptureKit）与离线文字识别（Vision）。
// 捕获时自动排除 Tsumigeya 自身窗口，因此半透明选区框无需隐藏也不会遮挡游戏字幕。
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

enum ScreenOCRLanguage: String, CaseIterable, Identifiable, Sendable {
    case japanese
    case english
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .japanese: return L("日语")
        case .english: return L("英语")
        case .auto: return L("自动（日/中/英）")
        }
    }

    var recognitionLanguages: [String] {
        switch self {
        case .japanese: return ["ja-JP", "en-US"]
        case .english: return ["en-US"]
        case .auto: return ["ja-JP", "zh-Hans", "en-US"]
        }
    }
}

enum ScreenOCRError: Error, LocalizedError, Sendable {
    case permissionDenied
    case noMatchingDisplay
    case invalidRegion
    case captureFailed(String)
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L("尚未授予「屏幕录制」权限。请在系统设置 → 隐私与安全性 → 录屏与系统录音中允许 Tsumigeya 后重试。")
        case .noMatchingDisplay:
            return L("找不到选区所在的显示器。")
        case .invalidRegion:
            return L("识别区域过小，请调大选区框后重试。")
        case .captureFailed(let detail):
            return String(format: L("捕获游戏画面失败：%@"), detail)
        case .recognitionFailed(let detail):
            return String(format: L("本地文字识别失败：%@"), detail)
        }
    }
}

enum ScreenOCREngine {
    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// 捕获 AppKit 屏幕坐标系下的 `appKitRect` 并执行 Vision 本地 OCR，返回从上到下排序的文本行。
    static func captureAndRecognize(
        appKitRect: CGRect,
        primaryScreenHeight: CGFloat,
        scaleFactor: CGFloat,
        language: ScreenOCRLanguage
    ) async throws -> [String] {
        guard appKitRect.width >= 24, appKitRect.height >= 16 else {
            throw ScreenOCRError.invalidRegion
        }
        guard hasPermission() else {
            throw ScreenOCRError.permissionDenied
        }

        // AppKit 坐标（左下原点）转 Quartz 全局坐标（左上原点）。
        let quartzRect = CGRect(
            x: appKitRect.origin.x,
            y: primaryScreenHeight - appKitRect.maxY,
            width: appKitRect.width,
            height: appKitRect.height
        )

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenOCRError.captureFailed(error.localizedDescription)
        }

        let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
            throw ScreenOCRError.noMatchingDisplay
        }

        let localX = max(0, quartzRect.origin.x - display.frame.origin.x)
        let localY = max(0, quartzRect.origin.y - display.frame.origin.y)
        let maxW = max(0, display.frame.width - localX)
        let maxH = max(0, display.frame.height - localY)
        let clampedRect = CGRect(
            x: localX,
            y: localY,
            width: min(quartzRect.width, maxW),
            height: min(quartzRect.height, maxH)
        )
        guard clampedRect.width >= 16, clampedRect.height >= 12 else {
            throw ScreenOCRError.invalidRegion
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.sourceRect = clampedRect
        let effectiveScale = max(1.0, min(2.0, scaleFactor))
        config.width = max(1, Int((clampedRect.width * effectiveScale).rounded()))
        config.height = max(1, Int((clampedRect.height * effectiveScale).rounded()))
        config.showsCursor = false

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw ScreenOCRError.captureFailed(error.localizedDescription)
        }

        return try await Task.detached(priority: .userInitiated) {
            try recognizeText(in: image, languages: language.recognitionLanguages)
        }.value
    }

    private static func recognizeText(in image: CGImage, languages: [String]) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw ScreenOCRError.recognitionFailed(error.localizedDescription)
        }

        let observations = (request.results ?? [])
            .sorted { lhs, rhs in
                // Vision 坐标原点在左下，Y 越大越靠上；同行按 X 从左到右排序。
                if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.03 {
                    return lhs.boundingBox.midY > rhs.boundingBox.midY
                }
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }

        return observations.compactMap { $0.topCandidates(1).first?.string }
    }
}
