import CoreBluetooth
import Foundation

/// The Bluetooth connection to the mouse. Everything runs on the main thread.
final class MouseLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum State: Equatable {
        case bluetoothOff, notAllowed, searching, connecting, ready
    }

    var onState: ((State) -> Void)?
    var onPacket: ((MousePacket) -> Void)?

    private(set) var state = State.searching {
        didSet {
            guard state != oldValue else { return }
            Log.write("bluetooth: \(state)")
            onState?(state)
        }
    }

    // Services the mouse offers. The last part of each ID says what it's for.
    private static let controlService = CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1910")
    private static let audioService = CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1911")
    private static let shortControl = CBUUID(string: "1910")
    private static let shortAudio = CBUUID(string: "1911")
    private static let batteryService = CBUUID(string: "180F")
    private static let deviceInfo = CBUUID(string: "180A")
    private static let batteryLevel = CBUUID(string: "2A19")

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeTo: CBCharacteristic?
    private var rejected = Set<UUID>()
    private var attemptStarted = Date()
    private var timer: Timer?

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func send(_ command: MouseCommand) {
        guard state == .ready, let peripheral = peripheral, let target = writeTo else { return }
        let type: CBCharacteristicWriteType = target.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data(command.bytes), for: target, type: type)
        Log.write("sent \(command)")
    }

    /// Drops the connection and looks for the mouse again.
    func reconnect() {
        rejected = []
        if let current = peripheral { central.cancelPeripheralConnection(current) }
        forget()
        check()
    }

    private func forget() {
        peripheral?.delegate = nil
        peripheral = nil
        writeTo = nil
        if central.state == .poweredOn { state = .searching }
    }

    private func check() {
        guard central.state == .poweredOn else { return }
        if peripheral != nil {
            if state != .ready && Date().timeIntervalSince(attemptStarted) > 12 {
                Log.write("connection attempt took too long, trying again")
                reconnect()
            }
            return
        }
        // The mouse is already paired with the Mac, so we join that connection rather than scanning.
        let connected = central.retrieveConnectedPeripherals(withServices: [
            MouseLink.controlService, MouseLink.audioService, MouseLink.shortControl, MouseLink.shortAudio, MouseLink.deviceInfo,
        ])
        let ranked = connected
            .filter { !rejected.contains($0.identifier) }
            .sorted { MouseLink.likely($0.name) && !MouseLink.likely($1.name) }
        guard let next = ranked.first else {
            // Give rejected devices another chance later: the mouse may have been waking up.
            rejected = []
            return
        }
        Log.write("trying \(MouseLink.likely(next.name) ? "\"\(next.name ?? "")\"" : "another Bluetooth device")")
        peripheral = next
        next.delegate = self
        attemptStarted = Date()
        state = .connecting
        central.connect(next, options: nil)
    }

    private static func likely(_ name: String?) -> Bool {
        let lower = (name ?? "").lowercased()
        return ["cheer", "imouse", "iting", "smartmouse"].contains { lower.contains($0) }
    }

    private static func tail(_ id: CBUUID) -> UInt8 {
        return id.data.last ?? 0
    }

    private static func isControl(_ id: CBUUID) -> Bool { return id == controlService || id == shortControl }
    private static func isAudio(_ id: CBUUID) -> Bool { return id == audioService || id == shortAudio }

    // MARK: Connection events

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            state = .searching
            check()
        case .unauthorized:
            forget()
            state = .notAllowed
        default:
            forget()
            state = .bluetoothOff
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        Log.write("couldn't connect: \(error?.localizedDescription ?? "no reason given")")
        rejected.insert(peripheral.identifier)
        forget()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        Log.write("disconnected")
        forget()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        let services = peripheral.services ?? []
        guard services.contains(where: { MouseLink.isControl($0.uuid) }) else {
            // Not our mouse. Let go without touching it.
            rejected.insert(peripheral.identifier)
            central.cancelPeripheralConnection(peripheral)
            forget()
            check()
            return
        }
        Log.write("services: " + services.map { $0.uuid.uuidString }.joined(separator: ", "))
        for service in services where MouseLink.isControl(service.uuid) || MouseLink.isAudio(service.uuid) || service.uuid == MouseLink.batteryService {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        for item in service.characteristics ?? [] {
            Log.write("channel \(item.uuid.uuidString) in \(service.uuid.uuidString), properties \(item.properties.rawValue)")
            let canNotify = item.properties.contains(.notify) || item.properties.contains(.indicate)
            if service.uuid == MouseLink.batteryService {
                if item.uuid == MouseLink.batteryLevel {
                    peripheral.readValue(for: item)
                    if canNotify { peripheral.setNotifyValue(true, for: item) }
                }
            } else if MouseLink.isAudio(service.uuid) {
                if MouseLink.tail(item.uuid) == 0x18 && canNotify {
                    peripheral.setNotifyValue(true, for: item)
                }
            } else {
                switch MouseLink.tail(item.uuid) {
                case 0x10, 0x14: // buttons and status, microphone
                    if canNotify { peripheral.setNotifyValue(true, for: item) }
                case 0x11:
                    writeTo = item
                default:
                    break
                }
            }
        }
        if MouseLink.isControl(service.uuid) && writeTo != nil {
            // Give the notification requests a moment, as the mouse's own app does.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self, self.peripheral === peripheral else { return }
                self.state = .ready
                self.send(.hostIsMac)
                self.send(.askStatus)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            Log.write("couldn't listen on \(characteristic.uuid.uuidString): \(error.localizedDescription)")
        } else {
            Log.write("listening on \(characteristic.uuid.uuidString)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, let value = characteristic.value, !value.isEmpty else { return }
        onPacket?(MousePacket.parse([UInt8](value)))
    }
}
