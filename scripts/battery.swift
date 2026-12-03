#!/usr/bin/env swift
import CoreBluetooth
import Foundation

let keyboardName = "Charybdis"
let peripheralLabel = "Peripheral 0"
let batteryService = CBUUID(string: "180F")
let batteryLevel = CBUUID(string: "2A19")
let userDescription = CBUUID(string: CBUUIDCharacteristicUserDescriptionString)
let timeoutSeconds: TimeInterval = 10

struct Reading {
    var level: UInt8?
    var label: String?
}

final class BatteryReader: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var keyboard: CBPeripheral?
    private var readings: [ObjectIdentifier: Reading] = [:]
    private var serviceOrder: [ObjectIdentifier] = []
    private var pending = 0

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            let connected = central.retrieveConnectedPeripherals(withServices: [batteryService])
            guard let match = connected.first(where: { $0.name == keyboardName }) else {
                fail("\(keyboardName) is not connected over Bluetooth.")
            }
            keyboard = match
            match.delegate = self
            central.connect(match)
        case .unauthorized:
            fail("Bluetooth access denied. Allow it for this terminal in System Settings > Privacy & Security > Bluetooth.")
        case .poweredOff:
            fail("Bluetooth is off.")
        case .unknown, .resetting:
            break
        default:
            fail("Bluetooth is not available.")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([batteryService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        fail("Could not connect to \(keyboardName): \(error?.localizedDescription ?? "unknown error")")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services?.filter { $0.uuid == batteryService } ?? []
        guard error == nil, !services.isEmpty else {
            fail("No battery service found on \(keyboardName).")
        }
        for service in services {
            serviceOrder.append(ObjectIdentifier(service))
            readings[ObjectIdentifier(service)] = Reading()
            begin()
            peripheral.discoverCharacteristics([batteryLevel], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] where characteristic.uuid == batteryLevel {
            begin()
            peripheral.readValue(for: characteristic)
            begin()
            peripheral.discoverDescriptors(for: characteristic)
        }
        end()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        for descriptor in characteristic.descriptors ?? [] where descriptor.uuid == userDescription {
            begin()
            peripheral.readValue(for: descriptor)
        }
        end()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil, let service = characteristic.service {
            readings[ObjectIdentifier(service)]?.level = characteristic.value?.first
        }
        end()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        if error == nil, let service = descriptor.characteristic?.service {
            let label = (descriptor.value as? String) ?? (descriptor.value as? Data).flatMap { String(data: $0, encoding: .utf8) }
            readings[ObjectIdentifier(service)]?.label = label
        }
        end()
    }

    private func begin() {
        pending += 1
    }

    private func end() {
        pending -= 1
        if pending == 0 {
            report()
        }
    }

    private func report() {
        for id in serviceOrder {
            guard let reading = readings[id] else { continue }
            let level = reading.level.map { "\($0)%" } ?? "unknown"
            print("\(halfName(for: reading.label)): \(level)")
        }
        exit(0)
    }

    private func halfName(for label: String?) -> String {
        switch label {
        case nil: return "Right"
        case peripheralLabel: return "Left"
        case let other?: return other
        }
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let reader = BatteryReader()
DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
    fail("Timed out while reading battery levels.")
}
RunLoop.main.run()
