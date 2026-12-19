///|
/// One paired supplier result, never a contact, factory or buyer location.
#derive(ToJson, FromJson, Debug, Eq)
pub(all) struct Award {
  supplier : String
  address : String
  amount : String
  region : String
  buyer : String
}

///|
fn clean_field(s : String, n : Int32) -> Bool {
  s.trim().length() is (1..<=512) &&
  s.length() <= n &&
  !s.contains("\n") &&
  !s.contains("\r") &&
  !s.contains("|") &&
  !s.contains("｜") &&
  !s.contains("电话") &&
  !s.contains("联系人") &&
  !s.contains("@")
}

///|
fn Award::excerpt(a : Award) -> String raise {
  guard clean_field(a.supplier, 120) &&
    clean_field(a.address, 160) &&
    clean_field(a.amount, 50) &&
    clean_field(a.region, 32) &&
    clean_field(a.buyer, 120) &&
    !a.address.contains("供应商") &&
    !a.address.contains("采购人") &&
    !a.address.contains("代理机构") &&
    !a.address.contains("：") &&
    !a.address.contains("；") &&
    !a.address.contains("、") &&
    !a.supplier.contains("、") &&
    !a.supplier.contains("联合体") &&
    !a.supplier.contains("地址") &&
    !a.supplier.contains("；") &&
    !a.supplier.contains("供应商") &&
    !a.supplier.contains("采购人") &&
    !a.address.contains("中标") &&
    !a.address.contains("成交") else {
    fail("Unpaired supplier")
  }
  "供应商名称：\{a.supplier}｜供应商地址：\{a.address}｜中标金额：\{a.amount}｜公告地区：\{a.region}｜采购人：\{a.buyer}"
}

///|
/// Decode a structured national award excerpt. Never search across role boundaries.
/// ```moonbit nocheck
/// let supplier = row.award().supplier
/// ```
pub fn Row::award(r : Row) -> Award raise {
  guard r.kind is ("supplier_award" | "reviewed_award") &&
    clean_field(r.source_id, 128) &&
    r.excerpt.split("｜").to_array() is [name, addr, amount, region, buyer] &&
    name.strip_prefix("供应商名称：") is Some(n) &&
    addr.strip_prefix("供应商地址：") is Some(a) &&
    amount.strip_prefix("中标金额：") is Some(m) &&
    region.strip_prefix("公告地区：") is Some(p) &&
    buyer.strip_prefix("采购人：") is Some(b) else {
    fail("Not a supplier award")
  }
  let data : Award = {
    supplier: n.to_owned(),
    address: a.to_owned(),
    amount: m.to_owned(),
    region: p.to_owned(),
    buyer: b.to_owned(),
  }
  guard data.excerpt() == r.excerpt else { fail("Unrecognized supplier row") }
  data
}

///|
fn normalized_address(address : String) -> String {
  address
  .replace_all(old=" ", new="")
  .replace_all(old="　", new="")
  .replace_all(old="北京市市辖区", new="北京市")
}

///|
/// Reverse query by an explicit administrative prefix, across publishing regions.
/// Uses only paired supplier-address fields, grouping duplicate project awards.
/// ```moonbit nocheck
/// let rows = dataset.suppliers("北京市昌平区")
/// ```
pub fn Dataset::suppliers(
  self : Dataset,
  locality : String,
) -> Array[Row] raise {
  ignore(self.version())
  guard locality.length() is (3..<=40) &&
    locality.iter().all(c => c is ('一'..<='鿿')) &&
    (
      locality.has_suffix("区") ||
      locality.has_suffix("市") ||
      locality.has_suffix("县")
    ) &&
    self.feeds.length() > 0 &&
    self.feeds
    .iter()
    .all(f => {
      ToJson::to_json(f) == ToJson::to_json(national_feed()) ||
      ToJson::to_json(f) == ToJson::to_json(reviewed_feed())
    }) else {
    fail("Expected a national award feed and locality prefix")
  }
  let rows = self.records.copy()
  rows.sort_by((a, b) => {
    if a.published_on == b.published_on {
      a.id.compare(b.id)
    } else {
      b.published_on.compare(a.published_on)
    }
  })
  let seen = Set([])
  let matches = []
  for r in rows {
    let a = r.award()
    if r.kind == "reviewed_award" {
      let c : Card = {
        id: r.id,
        date: r.published_on,
        project: r.source_id,
        title: r.title,
        url: r.url,
        award: a,
      }
      guard valid_card_url(r.url, r.id, r.published_on) &&
        digest(ToJson::to_json(c).stringify()) == r.sha256 else {
        fail("Mismatched reviewed card")
      }
    } else {
      guard valid_award_url(r.url, r.id, r.published_on) else {
        fail("Mismatched national notice identity")
      }
    }
    let id = r.source_id + "|" + a.supplier
    if seen.contains(id) {
      continue
    }
    seen.insert(id)
    if normalized_address(a.address).has_prefix(locality) {
      matches.push(r)
    }
  }
  matches
}

///|
fn national_feed() -> Feed {
  {
    name: "suppliers",
    kind: "supplier_award",
    revision: "ggzy-v1",
    prefix: "https://www.ggzy.gov.cn/information/deal/html/b/",
  }
}

///|
fn valid_award_url(url : String, id : String, day : String) -> Bool {
  guard url.strip_prefix(national_feed().prefix) is Some(rest) &&
    rest.split("/").to_array() is [region, "0202", date, file] else {
    return false
  }
  region.length() == 6 &&
  region.iter().all(c => c is ('0'..<='9')) &&
  date == day.replace_all(old="-", new="")[:] &&
  file == (id + ".html")[:] &&
  id.length() is (16..<=64) &&
  id.iter().all(c => c is ('0'..<='9' | 'a'..<='f' | 'A'..<='F' | '-'))
}
