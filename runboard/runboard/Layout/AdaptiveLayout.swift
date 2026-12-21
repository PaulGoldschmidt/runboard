//
//  AdaptiveLayout.swift
//  runboard
//
//  Layout decisions are driven by size classes and available space, never by
//  device model, so the same code serves a regular iPhone, iPhone Duo's
//  outer display (compact width) and its inner display (regular x regular,
//  resizable, shared in Split View, and divided by the fold when partially
//  open).
//

import SwiftUI

/// How a screen arranges its content for the current window.
enum ScreenLayout: Equatable {
    /// Compact width, regular height: a phone in portrait, iPhone Duo closed.
    case stacked
    /// Compact height: any phone in landscape, including iPhone Duo closed.
    /// Too short for fixed panes, so one scrolling column.
    case scrolling
    /// Regular width and height: iPhone Duo's inner display. Two panes.
    case split

    init(horizontal: UserInterfaceSizeClass?, vertical: UserInterfaceSizeClass?) {
        if vertical == .compact {
            self = .scrolling
        } else if horizontal == .regular {
            self = .split
        } else {
            self = .stacked
        }
    }
}

/// Two related panes, primary first (top or leading).
///
/// On iOS 27.1+ in a regular x regular window (iPhone Duo's inner display)
/// this is an `ArrangementView`, which keeps the panes on separate sides of
/// the fold when the device is partially open and stacks them when the
/// window is taller than wide. On older systems it is a plain side-by-side
/// or stacked split.
///
/// Don't put this inside a scroll view, list or split view: each pane must be
/// fully visible so nothing ends up under the fold.
struct TwoPaneLayout<Primary: View, Secondary: View>: View {
    /// Share of the space for the primary pane when side by side / stacked.
    var horizontalRatio: CGFloat = 0.45
    var verticalRatio: CGFloat = 0.58
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        if #available(iOS 27.1, *) {
            if verticalSizeClass == .regular {
                ArrangementView {
                    primary
                        .splitArrangementLayoutRatio(
                            idealHorizontal: horizontalRatio,
                            idealVertical: verticalRatio
                        )
                } secondary: {
                    secondary
                }
                .arrangementViewStyle(.split)
            } else {
                fallback
            }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        GeometryReader { proxy in
            let sideBySide = proxy.size.width >= proxy.size.height
            let layout = sideBySide
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))
            layout {
                primary
                    .frame(
                        width: sideBySide ? proxy.size.width * horizontalRatio : nil,
                        height: sideBySide ? nil : proxy.size.height * verticalRatio
                    )
                secondary
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

extension View {
    /// Centers content and caps its width, so rows and buttons keep a
    /// readable size on wide windows instead of stretching edge to edge.
    func readableWidth(_ maxWidth: CGFloat = Theme.readableWidth) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}
