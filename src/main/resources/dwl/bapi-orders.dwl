%dw 2.0
output application/java
/*
 * ผลของ parallel-foreach (BAPI_SALESORDER_GETLIST ทีละลูกค้า, XML จาก SAP Connector)
 * ตาราง SALES_ORDERS (BAPIORDERS) มีหนึ่งแถวต่อรายการสินค้า จึง groupBy SD_DOC เหมือน sapsim-to-bapi.dwl
 * -> { orders: [ { VBELN, KUNNR, AUDAT, NETWR, WAERK, GBSTK, LAST_CHANGED, ITEMS: [ { POSNR, MATNR, ARKTX, KWMENG, VRKME, NETWR } ] } ] }
 * ชื่อ field ของ BAPIORDERS ต้องตรวจกับ SAP จริงใน spike
 * GBSTK: DOC_STATUS ของ BAPI อาจเป็นข้อความ ไม่ใช่รหัส A/B/C ต้องตรวจใน spike (ถ้าไม่ตรง status จะเป็น UNKNOWN)
 */
fun dats(d) = if (d == null) null else (d as String) replace "-" with ""
fun num(n) = if (n == null or trim(n as String) == "") null else (trim(n as String) as Number)
var rows = flatten((payload map $.payload) map (r) ->
  r.BAPI_SALESORDER_GETLIST.tables.SALES_ORDERS.*row default [])
---
{
  orders: (rows groupBy $.SD_DOC) pluck ((items, vbeln) -> do {
    var h = items[0]
    ---
    {
      VBELN: h.SD_DOC,
      KUNNR: h.SOLD_TO,
      AUDAT: dats(h.DOC_DATE),
      NETWR: num(h.NET_VAL_HD),
      WAERK: trim(h.CURRENCY default ""),
      GBSTK: h.DOC_STATUS,
      LAST_CHANGED: vars.sapNow,
      ITEMS: (items filter ($.ITM_NUMBER != null)) map {
        POSNR: $.ITM_NUMBER,
        MATNR: $.MATERIAL,
        ARKTX: $.SHORT_TEXT,
        KWMENG: num($.REQ_QTY),
        VRKME: $.SALES_UNIT,
        NETWR: num($.NET_VALUE)
      }
    }
  }) orderBy $.VBELN
}
