import Foundation

public enum NetworkService {
    public static func name(forPort port: UInt16) -> String? {
        switch port {
        case 20, 21: return "FTP"
        case 22: return "SSH"
        case 25, 465, 587: return "SMTP"
        case 53: return "DNS"
        case 80, 8080: return "HTTP"
        case 110, 995: return "POP3"
        case 123: return "NTP"
        case 143, 993: return "IMAP"
        case 443, 8443: return "HTTPS"
        case 853: return "DoT"
        case 1900: return "SSDP"
        case 3389: return "RDP"
        case 3478...3497: return "STUN"
        case 5223: return "APNs"
        case 5228: return "FCM"
        case 5353: return "mDNS"
        case 5900: return "VNC"
        case 7000: return "AirPlay"
        case 41641: return "Tailscale"
        default: return nil
        }
    }
}
