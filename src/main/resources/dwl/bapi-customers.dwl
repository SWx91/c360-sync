%dw 2.0
output application/java
/*
 * ผลของ parallel-foreach (BAPI_CUSTOMER_GETDETAIL2 ทีละลูกค้า, XML จาก SAP Connector)
 * -> สัญญาเดียวกับโหมด sim: { customers: [ { KUNNR, NAME1, NAME2, TELF1, ERDAT, SMTP_ADDR, LAST_CHANGED } ] }
 * ชื่อ field ของ BAPI (BAPICUSTOMER_04, BAPICUSTOMER_KNA1) ต้องตรวจกับ SAP จริงใน spike
 * วันที่: JCo อาจคืน yyyy-MM-dd หรือ yyyyMMdd จึงตัด "-" ให้เป็น yyyyMMdd เหมือน SAPSIM
 */
fun dats(d) = if (d == null) null else (d as String) replace "-" with ""
---
{
  customers: ((payload map $.payload) map (r) -> do {
    var b = r.BAPI_CUSTOMER_GETDETAIL2
    var addr = b.export.CUSTOMERADDRESS
    ---
    {
      KUNNR: b."import".CUSTOMERNO default addr.CUSTOMER,
      NAME1: addr.NAME,
      NAME2: addr.NAME_2,
      TELF1: addr.TEL1_NUMBR,
      ERDAT: dats(b.export.CUSTOMERGENERALDETAIL.CREATED_ON),
      SMTP_ADDR: addr.E_MAIL,
      // BAPI มาตรฐานไม่มีเวลาแก้ไข: ใช้เวลาเริ่มรอบ (vars.sapNow) แทน
      LAST_CHANGED: vars.sapNow
    }
  }) orderBy $.KUNNR
}
