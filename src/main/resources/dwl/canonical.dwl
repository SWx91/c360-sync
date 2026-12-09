%dw 2.0
/**
 * แปลงผลจาก sap-extract และ oracle-extract เป็น canonical schema แล้วแยก record ที่ไม่ผ่านไป rejects
 * input : { sap: { customers, orders }, oracle: { members } }
 * output: { customers, loyalty_members, sales_orders, rejects: [ { object, id, reason } ] }
 * เวลา (order_datetime, last_modified) เป็น UTC Zulu ตามที่ Data Cloud กำหนด
 * ไม่ join ลูกค้าข้ามระบบ: แต่ละ object ส่งแยกให้ Identity Resolution จับคู่ใน Data Cloud
 */
output application/java
import * from dwl::Normalize

var sap = payload.sap default {}
var ora = payload.oracle default {}

// GBSTK -> สถานะ: ค่าจาก config-poc.yaml (orderStatus.*) ยังรอยืนยันกับคนที่รู้ SAP
fun orderStatus(code) = do {
  var c = blankToNull(code)
  ---
  if (c == null) null else (p("orderStatus." ++ c) default "UNKNOWN")
}

// ต้องมีอีเมลหรือเบอร์โทรที่ใช้ได้อย่างน้อยหนึ่งอย่าง ไม่เช่นนั้น Identity Resolution จับคู่ไม่ได้ (TC-05)
fun contactReason(r) = if (r.email == null and r.phone == null) ["no valid email or phone"] else []

var customers = (sap.customers default []) map (c) -> do {
  var r = {
    customer_id: "SAP-" ++ c.KUNNR,
    sap_customer_no: c.KUNNR,
    first_name: blankToNull(c.NAME1),
    last_name: blankToNull(c.NAME2),
    email: normEmail(c.SMTP_ADDR),
    phone: normPhone(c.TELF1),
    created_date: sapDate(c.ERDAT),
    source_system: "SAP",
    last_modified: toUtc(c.LAST_CHANGED)
  }
  ---
  { record: r, reasons: contactReason(r) }
}

var members = (ora.members default []) map (m) -> do {
  var r = {
    member_id: "LOY-" ++ (m.MEMBER_ID as String),
    sap_customer_no: pad10(m.SAP_CUSTOMER_NO),
    first_name: blankToNull(m.FIRST_NAME),
    last_name: blankToNull(m.LAST_NAME),
    email: normEmail(m.EMAIL),
    phone: normPhone(m.MOBILE),
    tier: blankToNull(m.TIER),
    points_balance: toNumber(m.POINTS_BALANCE),
    expiring_points: toNumber(m.EXPIRING_POINTS) default 0,
    points_expiry_date: blankToNull(m.EXPIRY_DATE),
    source_system: "ORACLE",
    last_modified: toUtc(m.LAST_UPDATED)
  }
  ---
  {
    record: r,
    reasons: contactReason(r)
      ++ (if (r.points_balance == null) ["no points record"] else [])
      ++ (if ((r.points_balance default 0) < 0) ["negative points balance"] else [])
  }
}

var orders = (sap.orders default []) map (o) -> do {
  var r = {
    order_id: o.VBELN,
    customer_id: "SAP-" ++ o.KUNNR,
    sap_customer_no: o.KUNNR,
    order_datetime: sapDateTime(o.AUDAT),
    net_amount: toNumber(o.NETWR),
    currency: blankToNull(o.WAERK),
    status: orderStatus(o.GBSTK),
    status_code: blankToNull(o.GBSTK),
    item_count: sizeOf(o.ITEMS default []),
    source_system: "SAP",
    last_modified: toUtc(o.LAST_CHANGED)
  }
  ---
  {
    record: r,
    reasons: (if (r.order_datetime == null) ["invalid order date"] else [])
      ++ (if (r.net_amount == null) ["missing amount"] else [])
      ++ (if ((r.net_amount default 0) < 0) ["negative amount"] else [])
  }
}

fun rejectsOf(items, obj, idField) =
  (items filter !isEmpty($.reasons)) map {
    object: obj,
    id: $.record[idField],
    reason: $.reasons joinBy "; "
  }
---
{
  customers: (customers filter isEmpty($.reasons)) map $.record,
  loyalty_members: (members filter isEmpty($.reasons)) map $.record,
  sales_orders: (orders filter isEmpty($.reasons)) map $.record,
  rejects: rejectsOf(customers, "customer_profile", "customer_id")
        ++ rejectsOf(members, "loyalty_member", "member_id")
        ++ rejectsOf(orders, "sales_order", "order_id")
}
