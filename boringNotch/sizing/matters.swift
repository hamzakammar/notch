//
//  sizeMatters.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 05/08/24.
//

import Defaults
import Foundation
import QuartzCore
import SwiftUI

let downloadSneakSize: CGSize = .init(width: 65, height: 1)
let batterySneakSize: CGSize = .init(width: 160, height: 1)

let shadowPadding: CGFloat = 20
let openNotchSize: CGSize = .init(width: 640, height: 190)
let windowSize: CGSize = .init(width: openNotchSize.width, height: openNotchSize.height + shadowPadding)

/// The HQ tab's open size. Other tabs stay at `openNotchSize`. The closed notch is never this size.
@MainActor func hqOpenNotchSize(screenUUID: String? = nil) -> CGSize {
    let screen = screenUUID.flatMap { NSScreen.screen(withUUID: $0) } ?? NSScreen.main
    guard let screen else { return HQLayout.preferredPanel }
    let available = CGSize(
        width: screen.visibleFrame.width - 48,
        height: screen.visibleFrame.height - 24
    )
    return HQLayout.panelSize(available: available, minimum: openNotchSize)
}

@MainActor func openSize(for view: NotchViews, screenUUID: String?) -> CGSize {
    view == .hq ? hqOpenNotchSize(screenUUID: screenUUID) : openNotchSize
}
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

@MainActor func getScreenFrame(_ screenUUID: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }
    
    if let screen = selectedScreen {
        return screen.frame
    }
    
    return nil
}

@MainActor func getClosedNotchSize(screenUUID: String? = nil) -> CGSize {
    // Default notch size, to avoid using optionals
    var notchHeight: CGFloat = Defaults[.nonNotchHeight]
    var notchWidth: CGFloat = 185

    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }

    // Check if the screen is available
    if let screen = selectedScreen {
        // Calculate and set the exact width of the notch
        if let topLeftNotchpadding: CGFloat = screen.auxiliaryTopLeftArea?.width,
           let topRightNotchpadding: CGFloat = screen.auxiliaryTopRightArea?.width
        {
            notchWidth = screen.frame.width - topLeftNotchpadding - topRightNotchpadding + 4
        }

        // Check if the Mac has a notch
        if screen.safeAreaInsets.top > 0 {
            // This is a display WITH a notch - use notch height settings
            notchHeight = Defaults[.notchHeight]
            if Defaults[.notchHeightMode] == .matchRealNotchSize {
                notchHeight = screen.safeAreaInsets.top
            } else if Defaults[.notchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        } else {
            // This is a display WITHOUT a notch - use non-notch height settings
            notchHeight = Defaults[.nonNotchHeight]
            if Defaults[.nonNotchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        }
    }

    return .init(width: notchWidth, height: notchHeight)
}

/// The panel window stays the normal `windowSize` except while the HQ tab is open,
/// when it grows so the larger notch is not clipped. The top edge stays on the screen top.
@MainActor enum NotchWindowFit {
    private static var shrink: DispatchWorkItem?

    static func sync(state: NotchState, notchSize: CGSize) {
        let expanded = state == .open && (notchSize.width > openNotchSize.width + 0.5 || notchSize.height > openNotchSize.height + 0.5)
        let target = expanded
            ? NSSize(width: notchSize.width, height: notchSize.height + shadowPadding)
            : NSSize(width: windowSize.width, height: windowSize.height)
        shrink?.cancel()
        shrink = nil
        if expanded {
            apply(target, animated: false)
        } else {
            let work = DispatchWorkItem { apply(target, animated: true) }
            shrink = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
        }
    }

    private static func apply(_ size: NSSize, animated: Bool) {
        for window in NSApp.windows where window is BoringNotchSkyLightWindow {
            guard let screen = window.screen ?? NSScreen.main else { continue }
            let frame = screen.frame
            let width = min(size.width, frame.width - 8)
            let height = min(size.height, frame.height - 8)
            let rect = NSRect(
                x: frame.origin.x + (frame.width - width) / 2,
                y: frame.origin.y + frame.height - height,
                width: width,
                height: height
            )
            let current = window.frame
            if abs(current.width - width) < 0.5, abs(current.height - height) < 0.5,
               abs(current.origin.x - rect.origin.x) < 0.5, abs(current.origin.y - rect.origin.y) < 0.5 {
                return
            }
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.42
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    window.animator().setFrame(rect, display: true)
                }
            } else {
                window.setFrame(rect, display: true)
            }
        }
    }
}
