const checks = document.getElementById("checks");
const out = document.getElementById("out");
function check(name, ok, detail = "") {
  const li = document.createElement("li");
  li.className = ok ? "ok" : "ng";
  li.textContent = `${name}${detail ? ": " + detail : ""}`;
  checks.append(li);
}

(async () => {
  check("rendered inside side panel", true, `${innerWidth}x${innerHeight}`);
  check("chrome.sidePanel", !!chrome.sidePanel);
  try {
    const b = await chrome.sidePanel.getPanelBehavior();
    check("openPanelOnActionClick", b.openPanelOnActionClick === true);
  } catch (e) { check("getPanelBehavior", false, String(e)); }
  if (chrome.sidePanel.getLayout) {
    try { check("getLayout", true, (await chrome.sidePanel.getLayout()).side); }
    catch (e) { check("getLayout", false, String(e)); }
  }
  const { pending } = await chrome.storage.session.get("pending");
  if (pending) {
    out.textContent = "Context menu selection:\n" + pending;
    chrome.storage.session.remove("pending");
  }
})();

document.getElementById("read").onclick = async () => {
  const r = await chrome.runtime.sendMessage({ type: "page" });
  check("tabs + scripting (page read)", !r.error, r.error || r.url);
  out.textContent = JSON.stringify(r, null, 2);
};
