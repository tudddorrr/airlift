// sources: src/Support.swift src/MDNS.swift

import Foundation

@main
struct MDNSCheck {
    static func main() {
        let query = MDNS.query(name: "_googlecast._tcp.local")
        expect(query.count > 12, "query builds a packet")
        expect(query.contains(0x0C), "query asks for PTR records")
        expect(query[query.count - 1] == 0x01 && query[query.count - 2] == 0x80, "query sets the unicast-response bit")

        let response = Data(base64Encoded: "EjSEAAAAAAEAAAADC19nb29nbGVjYXN0BF90Y3AFbG9jYWwAAAwAAQAAEZQANzRPTEVENDhDNUVMQi5ERUtRTEpQLTk2MTA4ZjVhYjQyMTI4NmRjZDA3YjIzNTUwZWRjNTM5wAzALgAQgAEAABGUALkjaWQ9OTYxMDhmNWFiNDIxMjg2ZGNkMDdiMjM1NTBlZGM1MzkcZm49W0xHXSB3ZWJPUyBUViBPTEVENDhDNUVMQhZtZD1PTEVENDhDNUVMQi5ERUtRTEpQEmljPS9zZXR1cC9pY29uLnBuZwV2ZT0wNQRzdD0wCWNhPTI2MjE0OQRuZj0xD2JzPTYyMDNFOUU2NTNERCNjZD0yNTQ0MzhDOTIxNzAwMzQyRkJFMzQ0MjQ0MDMyOEQ2QcAuACGAAQAAAHgALQAAAAAfSSQ5NjEwOGY1YS1iNDIxLTI4NmQtY2QwNy1iMjM1NTBlZGM1MznAHcE8AAGAAQAAAHgABMCoAWg=")!
        let records = MDNS.parse(response)
        expect(records.count == 4, "response parses four records")

        let ptr = records.first { $0.type == 12 }
        expect(ptr?.ptrName == "OLED48C5ELB.DEKQLJP-96108f5ab421286dcd07b23550edc539._googlecast._tcp.local", "ptr names the cast instance")

        let txt = records.first { $0.type == 16 }?.txt
        expect(txt?["id"] == "96108f5ab421286dcd07b23550edc539", "txt carries the cast id")
        expect(txt?["fn"] == "[LG] webOS TV OLED48C5ELB", "txt carries the friendly name")

        let srv = records.first { $0.type == 33 }
        expect(srv?.srvTarget == "96108f5a-b421-286d-cd07-b23550edc539.local", "srv names the host")
        expect(srv?.srvPort == 8009, "srv carries the cast port")

        let address = records.first { $0.type == 1 }
        expect(address?.ipv4 == "192.168.1.104", "a record carries the ipv4 address")

        print("mdns checks passed")
    }
}
