//
//  LoopbackHTTP.swift
//  boringNotch
//
//  A tiny HTTP/1.1 server bound to 127.0.0.1. Agents POST status here.
//  Connections from any other address are dropped.
//

import Foundation
import Network

final class LoopbackHTTP {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.notch.loopback-http")
    private let onRequest: (String, String, Data) -> (Int, Data)

    init(onRequest: @escaping (String, String, Data) -> (Int, Data)) {
        self.onRequest = onRequest
    }

    func start(port: UInt16) throws {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: nwPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.receive(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func receive(_ connection: NWConnection) {
        guard isLoopback(connection) else {
            connection.cancel()
            return
        }
        connection.start(queue: queue)
        var buffer = Data()
        func readMore() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let data {
                    buffer.append(data)
                }
                if buffer.count > 256 * 1024 {
                    connection.cancel()
                    return
                }
                if let response = self.response(for: buffer) {
                    connection.send(content: response, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }
                if isComplete || error != nil {
                    connection.cancel()
                    return
                }
                readMore()
            }
        }
        readMore()
    }

    private func response(for buffer: Data) -> Data? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(data: buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound), encoding: .utf8) ?? ""
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let request = lines.first else { return nil }
        let parts = request.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])
        var length = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { continue }
            length = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? 0
        }
        let bodyStart = headerEnd.upperBound
        guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { return nil }
        let body = buffer.subdata(in: bodyStart..<buffer.index(bodyStart, offsetBy: length))
        let (status, payload) = onRequest(method, path, body)
        var header = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\n"
        header += "Content-Type: application/json\r\n"
        header += "Content-Length: \(payload.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var bytes = Data(header.utf8)
        bytes.append(payload)
        return bytes
    }

    private func isLoopback(_ connection: NWConnection) -> Bool {
        switch connection.endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let address):
                return address == IPv4Address("127.0.0.1")
            case .ipv6(let address):
                return address == IPv6Address("::1")
            default:
                return false
            }
        default:
            // The listener is already bound to loopback. An endpoint that is
            // not a host yet is still a local connection.
            return true
        }
    }
}
