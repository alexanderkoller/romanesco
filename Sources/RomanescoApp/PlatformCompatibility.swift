import SwiftUI

#if canImport(UIKit)
import UIKit
typealias RomanescoPlatformImage = UIImage

func romanescoImage(data: Data) -> RomanescoPlatformImage? {
    UIImage(data: data)
}

func romanescoImage(cgImage: CGImage) -> RomanescoPlatformImage {
    UIImage(cgImage: cgImage)
}

func romanescoJPEGData(from image: RomanescoPlatformImage, quality: CGFloat) -> Data? {
    image.jpegData(compressionQuality: quality)
}

func romanescoPreparedImage(_ image: RomanescoPlatformImage) -> RomanescoPlatformImage {
    image.preparingForDisplay() ?? image
}

func romanescoImageCost(_ image: RomanescoPlatformImage) -> Int {
    image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
}

extension Image {
    init(romanescoImage image: RomanescoPlatformImage) {
        self.init(uiImage: image)
    }
}
#elseif canImport(AppKit)
import AppKit
typealias RomanescoPlatformImage = NSImage

func romanescoImage(data: Data) -> RomanescoPlatformImage? {
    NSImage(data: data)
}

func romanescoImage(cgImage: CGImage) -> RomanescoPlatformImage {
    NSImage(cgImage: cgImage, size: .zero)
}

func romanescoJPEGData(from image: RomanescoPlatformImage, quality: CGFloat) -> Data? {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    return NSBitmapImageRep(cgImage: cgImage).representation(
        using: .jpeg,
        properties: [.compressionFactor: quality]
    )
}

func romanescoPreparedImage(_ image: RomanescoPlatformImage) -> RomanescoPlatformImage {
    image
}

func romanescoImageCost(_ image: RomanescoPlatformImage) -> Int {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
    return cgImage.bytesPerRow * cgImage.height
}

extension Image {
    init(romanescoImage image: RomanescoPlatformImage) {
        self.init(nsImage: image)
    }
}
#endif

extension View {
    @ViewBuilder
    func romanescoCategoryPickerSheet() -> some View {
#if os(macOS)
        frame(minWidth: 420, idealWidth: 480, minHeight: 360, idealHeight: 480)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoInlineNavigationTitle() -> some View {
#if os(iOS)
        navigationBarTitleDisplayMode(.inline)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoDecimalKeyboard() -> some View {
#if os(iOS)
        keyboardType(.decimalPad)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoURLKeyboard() -> some View {
#if os(iOS)
        keyboardType(.URL)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoNoAutocapitalization() -> some View {
#if os(iOS)
        textInputAutocapitalization(.never)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoAlwaysEditing() -> some View {
#if os(iOS)
        environment(\.editMode, .constant(.active))
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoFullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
#if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
#else
        sheet(isPresented: isPresented, content: content)
#endif
    }

    @ViewBuilder
    func romanescoPhotoPagerStyle(showsIndex: Bool) -> some View {
#if os(iOS)
        tabViewStyle(.page(indexDisplayMode: showsIndex ? .automatic : .never))
#else
        tabViewStyle(.automatic)
#endif
    }
}

@MainActor
func romanescoAccessibilityAnnouncement(_ message: String?) {
    guard let message, !message.isEmpty else { return }
#if canImport(UIKit)
    UIAccessibility.post(notification: .announcement, argument: message)
#elseif canImport(AppKit)
    NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ]
    )
#endif
}
