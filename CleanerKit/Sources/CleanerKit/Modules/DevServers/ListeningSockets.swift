import Darwin
import Foundation

public enum ListeningSockets {
    public static func listeningPorts(of pid: pid_t) -> [UInt16] {
        guard let descriptors = fileDescriptors(of: pid) else { return [] }

        var ports: [UInt16] = []
        for descriptor in descriptors where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            let read = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size)
            guard read == size else { continue }
            guard info.psi.soi_kind == SOCKINFO_TCP else { continue }
            // Only listening sockets: an outgoing connection is not a server.
            guard info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }

            // The kernel keeps the local port in network order.
            let port = UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            ports.append(UInt16(bigEndian: port))
        }
        return ports
    }

    private static func fileDescriptors(of pid: pid_t) -> [proc_fdinfo]? {
        let sized = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard sized > 0 else { return nil }

        // The table can grow while it is read, so the buffer is larger than asked and trimmed to what was
        // written.
        let stride = MemoryLayout<proc_fdinfo>.stride
        let capacity = Int(sized) / stride + 32
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let written = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(capacity * stride))
        guard written > 0 else { return nil }
        return Array(descriptors.prefix(Int(written) / stride))
    }
}
