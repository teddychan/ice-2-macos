//
//  IceBarClickClose.swift
//  Ice
//

import CoreGraphics
import Foundation

enum IceBarClickClose {
    static let window: TimeInterval = 1
    static let slop: CGFloat = 20

    static func isSameClick(previous: (time: Date, location: CGPoint)?, now: Date, mouse: CGPoint) -> Bool {
        guard let previous else {
            return false
        }
        let elapsed = now.timeIntervalSince(previous.time)
        let dx = mouse.x - previous.location.x
        let dy = mouse.y - previous.location.y
        let moved = (dx * dx + dy * dy).squareRoot()
        return elapsed >= 0 && elapsed < window && moved < slop
    }
}
