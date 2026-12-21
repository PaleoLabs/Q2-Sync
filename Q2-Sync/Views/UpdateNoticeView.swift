//
//  UpdateNoticeView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  What the update window says: a new QueueSync release, which replaces
//  Q2 Sync, with a link to get it (#182); no QueueSync release yet; or the
//  check didn't work. It says QueueSync replaces Q2 Sync, never that it's
//  a Q2 Sync update: they're separate apps.
//
//  HOW IT FITS
//  Shown by `AppUpdateModel` in an `UpdateWindow`.
//

import SwiftUI

/// The answer to a check for new versions.
enum UpdateNotice {
    case available(AppRelease)
    case upToDate
    /// The check failed, with the reason.
    case failed(String)
}

/// The update window's contents.
struct UpdateNoticeView: View {

    let notice: UpdateNotice
    /// This app's version.
    let currentVersion: String
    /// Opens QueueSync's download page.
    let download: () -> Void
    /// Stops the automatic checks offering this release.
    let skip: (AppRelease) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.headline)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                if case .available(let release) = notice {
                    Button("Skip This Version") { skip(release) }
                    Spacer()
                    Button("Later", action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Get QueueSync", action: download)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Spacer()
                    Button("OK", action: close)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var title: String {
        switch notice {
        case .available(let release): "QueueSync \(release.version) Is Available"
        case .upToDate: "No QueueSync Release Yet"
        case .failed: "Couldn't Check for Updates"
        }
    }

    private var message: String {
        switch notice {
        case .available:
            "Q2 Sync is no longer developed. QueueSync replaces it: free, open source, and for more players. "
                + "It's a separate app, so installing it doesn't change Q2 Sync."
        case .upToDate:
            "Q2 Sync \(currentVersion) is its last version. QueueSync will replace it; check again later."
        case .failed(let reason): reason
        }
    }
}

#Preview {
    UpdateNoticeView(notice: .available(AppRelease(tag: "v1.0.0")), currentVersion: "0.6.0",
                     download: {}, skip: { _ in }, close: {})
}
