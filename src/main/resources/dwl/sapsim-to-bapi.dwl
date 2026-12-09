%dw 2.0
/**
 * จัดแถวจาก SAPSIM ให้เป็นโครงที่ SAP adapter สัญญาว่าจะคืน (ทั้งโหมด sim และ rfc)
 *   vars.sapEntity = "customers" : แถวจาก KNA1 LEFT JOIN ADR6
 *   vars.sapEntity = "orders"    : แถวจาก VBAK LEFT JOIN VBAP (หนึ่งแถวต่อรายการสินค้า)
 * คงชื่อ field ของ SAP ไว้ ไม่ normalize ค่า (เป็นหน้าที่ของ canonical.dwl)
 * ยกเว้นตัดช่องว่างท้าย WAERK ซึ่งเกิดจาก CHAR(5) ของ Oracle เพราะ RFC คืนค่าที่ไม่มีช่องว่าง
 */
output application/java
var rows = payload default []
---
if (vars.sapEntity == "customers")
  {
    customers: rows map (r) -> {
      KUNNR: r.KUNNR,
      NAME1: r.NAME1,
      NAME2: r.NAME2,
      TELF1: r.TELF1,
      ERDAT: r.ERDAT,
      SMTP_ADDR: r.SMTP_ADDR,
      LAST_CHANGED: r.LAST_CHANGED
    }
  }
else
  {
    orders: (rows groupBy $.VBELN) pluck (items, vbeln) -> do {
      var h = items[0]
      ---
      {
        VBELN: h.VBELN,
        KUNNR: h.KUNNR,
        AUDAT: h.AUDAT,
        NETWR: h.NETWR,
        WAERK: trim(h.WAERK default ""),
        GBSTK: h.GBSTK,
        LAST_CHANGED: h.LAST_CHANGED,
        ITEMS: (items filter ($.POSNR != null)) map (i) -> {
          POSNR: i.POSNR,
          MATNR: i.MATNR,
          ARKTX: i.ARKTX,
          KWMENG: i.KWMENG,
          VRKME: i.VRKME,
          NETWR: i.ITEM_NETWR
        }
      }
    }
  }
