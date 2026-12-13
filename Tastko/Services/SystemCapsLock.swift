import Darwin
import IOKit
import IOKit.hidsystem
import Synchronization

// MARK: - SystemCapsLock
@MainActor
enum SystemCapsLock {
    private nonisolated static let cachedConnection = Mutex<io_connect_t>(IO_OBJECT_NULL)

    // MARK: - Read
    nonisolated static func currentState() -> Bool? {
        try? withConnection { connection in
            var state = false
            let result = IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &state)
            guard result == KERN_SUCCESS else {
                throw ConnectionError.ioKitStatus(
                    result,
                    "Could not read Caps Lock state (IOKit status \(result))."
                )
            }
            return state
        }
    }

    // MARK: - Toggle
    static func toggle() throws -> Bool {
        try withConnection { connection in
            let selector = Int32(kIOHIDCapsLockState)
            var currentState = false
            let getResult = IOHIDGetModifierLockState(connection, selector, &currentState)
            guard getResult == KERN_SUCCESS else {
                throw ConnectionError.ioKitStatus(
                    getResult,
                    "Could not read Caps Lock state (IOKit status \(getResult))."
                )
            }

            let requestedState = !currentState
            let setResult = IOHIDSetModifierLockState(connection, selector, requestedState)
            guard setResult == KERN_SUCCESS else {
                throw ConnectionError.ioKitStatus(
                    setResult,
                    "Could not set Caps Lock state (IOKit status \(setResult))."
                )
            }

            var verifiedState = false
            let verifyResult = IOHIDGetModifierLockState(connection, selector, &verifiedState)
            guard verifyResult == KERN_SUCCESS else {
                throw ConnectionError.ioKitStatus(
                    verifyResult,
                    "Could not verify Caps Lock state (IOKit status \(verifyResult))."
                )
            }
            guard verifiedState == requestedState else {
                throw KeyboardServiceError.deliveryFailed(
                    "Caps Lock did not change to the requested state."
                )
            }
            return verifiedState
        }
    }

    // MARK: - IOHID Connection
    private nonisolated enum ConnectionError: Error {
        case ioKitStatus(kern_return_t, String)
    }

    nonisolated private static func openConnection() throws -> io_connect_t {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem")
        )
        guard service != IO_OBJECT_NULL else {
            throw KeyboardServiceError.deliveryFailed("IOHIDSystem is unavailable.")
        }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = IO_OBJECT_NULL
        let openResult = IOServiceOpen(
            service,
            mach_task_self_,
            UInt32(kIOHIDParamConnectType),
            &connection
        )
        guard openResult == KERN_SUCCESS else {
            throw KeyboardServiceError.deliveryFailed(
                "Could not open IOHIDSystem (IOKit status \(openResult))."
            )
        }
        return connection
    }

    nonisolated private static func withConnection(
        _ body: (io_connect_t) throws -> Bool
    ) throws -> Bool {
        try cachedConnection.withLock { connection in
            if connection == IO_OBJECT_NULL {
                connection = try openConnection()
            }
            do {
                return try body(connection)
            }
            catch ConnectionError.ioKitStatus {
                // Connection may have become stale after sleep/wake; reopen once.
                IOServiceClose(connection)
                connection = IO_OBJECT_NULL
                connection = try openConnection()
                do {
                    return try body(connection)
                }
                catch ConnectionError.ioKitStatus(_, let retryMessage) {
                    IOServiceClose(connection)
                    connection = IO_OBJECT_NULL
                    throw KeyboardServiceError.deliveryFailed(retryMessage)
                }
                catch {
                    throw error
                }
            }
        }
    }
}
