%dw 2.0
/**
 * ฟังก์ชัน normalize ที่ canonical.dwl ใช้ แยกไว้เพื่อให้ MUnit ทดสอบทีละฟังก์ชันได้
 * ค่าที่ใช้ไม่ได้คืน null เสมอ (ไม่คืนค่าดิบ) เพื่อไม่ให้ข้อมูลผิดรูปแบบหลุดเข้า Data Cloud
 */
import leftPad from dw::core::Strings
import try from dw::Runtime

/** trim แล้วคืน null ถ้าว่าง */
fun blankToNull(s) = do {
  var t = trim((s default "") as String)
  ---
  if (isEmpty(t)) null else t
}

/** อีเมลตัวเล็กและ trim ถ้ารูปแบบไม่ถูกคืน null  เช่น "Somchai.J@Example.com " -> "somchai.j@example.com" */
fun normEmail(e) = do {
  var s = lower(trim((e default "") as String))
  ---
  if (s matches /^[^@\s]+@[^@\s]+\.[^@\s]+$/) s else null
}

/**
 * เบอร์โทรเป็น E.164 ถ้าแปลงไม่ได้หรือไม่ผ่าน ^\+[1-9][0-9]{7,14}$ คืน null
 *   "081-234-5678", "(081) 234 5678", "0812345678" -> "+66812345678"
 *   "66812345678", "+66 81 234 5678"               -> "+66812345678"
 */
fun normPhone(p) = do {
  var raw = trim((p default "") as String)
  var d = raw replace /[^0-9]/ with ""
  var e164 =
    if (sizeOf(d) < 2) ""
    else if (d startsWith "0") "+66" ++ d[1 to -1]
    else if (d startsWith "66") "+" ++ d
    else if (raw startsWith "+") "+" ++ d
    else ""
  ---
  if (e164 matches /^\+[1-9][0-9]{7,14}$/) e164 else null
}

/** เลขลูกค้า SAP 10 หลักมี 0 นำหน้า  เช่น "104523" -> "0000104523" */
fun pad10(n) = do {
  var t = blankToNull(n)
  ---
  if (t == null) null else leftPad(t, 10, "0")
}

/** วันที่ SAP yyyyMMdd -> yyyy-MM-dd ถ้าผิดรูปแบบหรือเป็น 00000000 คืน null */
fun sapDate(s) = do {
  var r = try(() -> (trim((s default "") as String) as Date {format: "yyyyMMdd"}) as String {format: "yyyy-MM-dd"})
  ---
  if (r.success) r.result else null
}

/**
 * เวลา ISO 8601 ที่มี offset -> UTC Zulu ตามที่ Data Cloud Ingestion API กำหนด (yyyy-MM-dd'T'HH:mm:ss.SSS'Z')
 * เช่น "2026-12-04T10:15:00.000+07:00" -> "2026-12-04T03:15:00.000Z"  ถ้าว่างหรือแปลงไม่ได้คืน null
 */
fun toUtc(s) = do {
  var r = try(() -> ((s as String) as DateTime >> "UTC") as String {format: "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"})
  ---
  if (s == null or !r.success) null else r.result
}

/**
 * วันที่ SAP yyyyMMdd -> เวลาเริ่มวันในเวลาไทย แล้วแปลงเป็น UTC
 * เช่น "20261128" -> 2026-11-28T00:00+07:00 -> "2026-11-27T17:00:00.000Z" (วันที่ใน UTC จึงเป็นวันก่อนหน้า)
 */
fun sapDateTime(s) = do {
  var d = sapDate(s)
  ---
  if (d == null) null else toUtc(d ++ "T00:00:00.000+07:00")
}

/** แปลงเป็นตัวเลข ถ้าว่างหรือแปลงไม่ได้คืน null */
fun toNumber(v) = do {
  var r = try(() -> v as Number)
  ---
  if (v == null or !r.success) null else r.result
}
