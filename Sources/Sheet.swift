import Foundation

/// Minimal, uncompressed OOXML. Values are inline strings (no formulas, macros or external relationships).
struct Workbook {
    private var bytes = Data()
    private var directory = Data()
    private var count = 0
    private static let table = (0..<256).map { value -> UInt32 in
        var code = UInt32(value)
        for _ in 0..<8 { code = (code >> 1) ^ (code & 1 == 1 ? 0xedb88320 : 0) }
        return code
    }
    private mutating func add(_ name:String,_ text:String) throws {
        let data = Data(text.utf8)
        let path = Data(name.utf8)
        guard let size = UInt32(exactly:data.count),let position = UInt32(exactly:bytes.count),
              let length = UInt16(exactly:path.count) else { throw Issue.incomplete }
        var crc = UInt32.max
        for b in data { crc = Self.table[Int((crc ^ UInt32(b)) & 0xff)] ^ (crc >> 8) }
        let digest = crc ^ UInt32.max
        var common = Data()
        common.short(20); common.short(0x800); common.short(0)
        common.short(0); common.short(0x5821)
        common.word(digest); common.word(size); common.word(size)
        common.short(length); common.short(0)
        bytes.word(0x04034b50); bytes.append(common); bytes.append(path); bytes.append(data)
        directory.word(0x02014b50); directory.short(20); directory.append(common)
        directory.short(0); directory.short(0); directory.short(0); directory.word(0); directory.word(position)
        directory.append(path); count += 1
    }
    private mutating func finish() throws -> Data {
        guard let offset = UInt32(exactly:bytes.count), let size = UInt32(exactly:directory.count),
              let n = UInt16(exactly:count) else { throw Issue.incomplete }
        bytes.append(directory); bytes.word(0x06054b50); bytes.short(0); bytes.short(0)
        bytes.short(n); bytes.short(n); bytes.word(size); bytes.word(offset); bytes.short(0)
        return bytes
    }
    static func xml(_ value:String) throws -> String {
        guard value.utf16.count <= 32767 else { throw Issue.message("单个字段超过 Excel 单元格限制，请改用手册。") }
        return String(value.unicodeScalars.filter { [9,10,13].contains($0.value) || ($0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff) })
            .replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
    }
    static func data(_ matrix:[[String]]) throws -> Data {
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let relationships = "http://schemas.openxmlformats.org/package/2006/relationships"
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        var archive = Workbook()
        try archive.add("[Content_Types].xml","""
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """)
        try archive.add("_rels/.rels","""
        <Relationships xmlns="\(relationships)"><Relationship Id="rId1" Type="\(rel)/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """)
        try archive.add("xl/workbook.xml","""
        <workbook xmlns="\(ns)" xmlns:r="\(rel)"><sheets><sheet name="选校清单" sheetId="1" r:id="rId1"/></sheets></workbook>
        """)
        try archive.add("xl/_rels/workbook.xml.rels","""
        <Relationships xmlns="\(relationships)"><Relationship Id="rId1" Type="\(rel)/worksheet" Target="worksheets/sheet1.xml"/>
        <Relationship Id="rId2" Type="\(rel)/styles" Target="styles.xml"/></Relationships>
        """)
        try archive.add("xl/styles.xml","""
        <styleSheet xmlns="\(ns)">
        <fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Arial"/></font></fonts>
        <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF243246"/></patternFill></fill></fills>
        <borders count="1"><border/></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
        <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
        """)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard let first = matrix.first, (1...26).contains(first.count), matrix.allSatisfy({$0.count == first.count}) else { throw Issue.incomplete }
        var xml = """
        <worksheet xmlns="\(ns)"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        <cols><col min="1" max="1" width="14" customWidth="1"/><col min="2" max="4" width="29" customWidth="1"/><col min="5" max="26" width="36" customWidth="1"/></cols><sheetData>
        """
        for (i,row) in matrix.enumerated() {
            xml += "<row r=\"\(i+1)\" ht=\"\(i == 0 ? 24 : 68)\" customHeight=\"1\">"
            for (col,value) in row.enumerated() {
                let cleaned = try Self.xml(value)
                xml += "<c r=\"\(alphabet[col])\(i+1)\" s=\"\(i == 0 ? 1 : 0)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(cleaned)</t></is></c>"
            }
            xml += "</row>"
        }
        xml += "</sheetData><autoFilter ref=\"A1:\(alphabet[first.count-1])\(matrix.count)\"/></worksheet>"
        try archive.add("xl/worksheets/sheet1.xml",xml)
        return try archive.finish()
    }
}
private extension Data {
    mutating func short(_ n:UInt16) { append(UInt8(truncatingIfNeeded:n)); append(UInt8(truncatingIfNeeded:n >> 8)) }
    mutating func word(_ n:UInt32) { short(UInt16(truncatingIfNeeded:n)); short(UInt16(truncatingIfNeeded:n >> 16)) }
}
