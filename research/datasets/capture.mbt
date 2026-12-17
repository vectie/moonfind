///|
/// Only a host-supplied transport can perform a read. The registry and
/// persisted data never carry executables or credentials. Reuse requires
/// both a URL match and a matching page digest. A frozen miss fails closed.
/// ```moonbit nocheck
/// let text = approved.capture(cache, url, true, fetch)
/// ```
pub async fn Feed::capture(
  self : Feed,
  cache : String,
  url : String,
  frozen : Bool,
  fetch : async (String) -> String,
) -> String {
  guard self.valid() && (url == self.prefix || self.admits(url)) else {
    fail("Unregistered interface path")
  }
  let path = cache + "/" + digest(url)
  let proof = path + ".sha256"
  if !@fs.exists(path) || !@fs.exists(proof) {
    guard !frozen && !@fs.exists(proof) else {
      fail("Missing frozen page or checksum")
    }
    @fs.mkdir(cache, recursive=true, permission=0o700, allow_exist=true)
    let lock = @fs.open(
      path + ".lock",
      mode=ReadWrite,
      create_mode=OpenOrCreate,
      permission=0o600,
    )
    defer lock.close()
    guard lock.try_lock(Exclusive) else { fail("Capture in progress") }
    if !@fs.exists(proof) {
      let raw = fetch(url)
      guard raw.length() is (1..<=2000000) else { fail("Invalid capture size") }
      @fs.write_file(path + ".part", raw, permission=0o600)
      @fs.rename(path + ".part", path, replace=true)
      @fs.write_file(proof + ".part", digest(raw), permission=0o600)
      @fs.rename(proof + ".part", proof, replace=false)
    }
  }
  let text = @fs.read_file(path).text()
  guard @fs.read_file(proof).text() == digest(text) else {
    fail("Changed source page")
  }
  text
}
