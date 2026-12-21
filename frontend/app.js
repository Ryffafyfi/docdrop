const $ = id => document.getElementById(id);
let me, shared = "";
function run(action) {
  return async event => {
    event?.preventDefault();
    $("msg").textContent = "";
    try { await action(); }
    catch (e) { $("msg").textContent = e.message; $("msg").scrollIntoView({block:"nearest"}); }
  };
}
async function api(url, options={}) {
  const headers = new Headers(options.headers);
  const r = await fetch("/api/" + url, {...options, headers, credentials:"same-origin"});
  if (r.status === 429) throw Error("Лимит запросов. Повторите через " + r.headers.get("Retry-After") + " с.");
  if (!r.ok) {
    const data = await r.json().catch(() => ({}));
    throw Error(data.detail || "Ошибка " + r.status + ". Проверьте доступ и размер файла.");
  }
  if (r.status !== 204) return r.json();
}
function share(f) {
  shared = f?.token || "";
  const base = me.wifi || location.origin;
  const url = base + "/" + shared;
  $("title").textContent = f ? "Ссылка на файл" : "Открыть на телефоне";
  $("hint").textContent = f ? (f.protected ? "Пароль передайте отдельно" : "Скачать может каждый, у кого есть ссылка") : "Подключитесь к той же сети Wi-Fi";
  $("home").textContent = f ? "" : base;
  $("result").hidden = !f;
  $("link").value = url;
  $("copy").textContent = "Копировать ссылку";
  $("qr").replaceChildren();
  if (["localhost","127.0.0.1"].includes(new URL(base).hostname)) {
    $("hint").textContent = "Доступ только на этом компьютере. Для QR-кода включите доступ по Wi-Fi.";
    return;
  }
  const qr = qrcode(0,"M");
  qr.addData(url);
  qr.make();
  const img = new Image();
  img.src = qr.createDataURL(6,24);
  img.alt = "QR-код ссылки";
  $("qr").append(img);
}
$("copy").onclick = run(async () => {
  $("link").select();
  try { await navigator.clipboard.writeText($("link").value); }
  catch { if (!document.execCommand("copy")) throw Error("Скопируйте выделенную ссылку вручную."); }
  $("copy").textContent = "Скопировано";
});
function button(parent, label, action) {
  const el = document.createElement("button");
  el.textContent = label;
  el.onclick = run(action);
  parent.append(el);
}
async function refresh(token) {
  const {files} = await api("files");
  $("items").textContent = files.length ? "" : "Здесь появятся ваши загрузки.";
  if (!files.some(f => f.token === shared && !f.blocked)) share();
  for (const f of files) {
    const path = "files/" + f.token;
    const row = document.createElement("article");
    row.className = "row";
    const text = document.createElement("div");
    const name = document.createElement("span");
    name.textContent = f.filename;
    text.append(name);
    const state = document.createElement("small");
    const expired = Date.parse(f.expires_at) <= Date.now();
    const status = f.blocked ? "Заблокирован" : expired ? "Срок истёк" : {clean:"Готово",pending:"Проверяется",rejected:"Отклонён"}[f.status];
    function showExpiry() {
      state.textContent = ["№ " + f.id, status, f.protected ? "С паролем" : "Без пароля", "До " + new Date(f.expires_at).toLocaleString("ru", {day:"numeric",month:"short",hour:"2-digit",minute:"2-digit"}), "Скачиваний " + f.downloads].join(" · ");
    }
    showExpiry();
    text.append(state);
    row.append(text);
    if (!f.blocked && !expired && f.status === "clean") {
      button(row, "Ссылка и QR", () => { share(f); $("share").scrollIntoView({block:"nearest"}); });
      button(row, "Переименовать", async () => {
        const filename = prompt("Новое имя файла с прежним расширением", f.filename);
        if (filename === null || filename === f.filename) return;
        const result = await api(path, {method:"PATCH", headers:{"Content-Type":"application/json"},
                                        body:JSON.stringify({filename})});
        f.filename = result.filename;
        name.textContent = f.filename;
      });
      const extend = document.createElement("button");
      extend.textContent = "+1 час";
      extend.title = "Продлить срок действия ссылки на час";
      extend.onclick = run(async () => {
        extend.disabled = true;
        try {
          const result = await api(path, {method:"PATCH", headers:{"Content-Type":"application/json"},
                                          body:JSON.stringify({extend:true})});
          f.expires_at = result.expires_at;
          showExpiry();
        } finally { extend.disabled = false; }
      });
      row.append(extend);
      const link = document.createElement("a");
      link.href = "/" + f.token;
      link.textContent = "Скачать";
      row.append(link);
      if (token === f.token) { share(f); $("share").scrollIntoView({block:"nearest"}); }
    } else if (token === f.token) $("msg").textContent = status + ". Обновите список через несколько секунд.";
    if (me.methods.includes("DELETE")) button(row,"Удалить",async () => {
      if (!confirm("Удалить файл и закрыть ссылку?")) return;
      await api(path,{method:"DELETE"});
      row.remove();
      if (shared === f.token) share();
    });
    $("items").append(row);
  }
}
async function enter() {
  me = await api("me");
  share();
  await refresh();
}
$("upload").onsubmit = run(async () => {
  if ($("file").files[0].size > 5242880) throw Error("Файл больше 5 МБ");
  $("send").disabled = true;
  try {
    const f = await api("files",{method:"POST",body:new FormData($("upload"))});
    $("upload").reset();
    await new Promise(resolve => setTimeout(resolve,900));
    await refresh(f.token);
  } finally { $("send").disabled = false; }
});
$("refresh").onclick = run(() => me ? refresh() : enter());
run(() => enter())();
