document.getElementById("refresh").onclick = loadFiles;


const STATUS_TEXT = { pending: "проверяется", clean: "готов", rejected: "отклонён" };
const MAX_SIZE = 5 * 1024 * 1024;

function rateMessage(response) {
  const seconds = Number(response.headers.get("Retry-After")) || 60;
  return `Лимит 10 запросов в минуту с одного IP. Повторите через ${seconds} с.`;
}

async function api(method, path, data) {
  const options = { method };
  if (data instanceof FormData) {
    options.body = data;                       // загрузка файла
  } else if (data) {
    options.body = JSON.stringify(data);       // переименование / продление
    options.headers = { "Content-Type": "application/json" };
  }
  const response = await fetch(path, options);
  if (response.status === 429) throw new Error(rateMessage(response));
  if (!response.ok) {
    const error = await response.json().catch(() => ({}));
    throw new Error(error.detail || "HTTP " + response.status);
  }
  return response.status === 204 ? null : response.json();
}


const drop = document.getElementById("drop");
const input = document.getElementById("file-input");
input.onchange = () => input.files[0] && uploadFile(input.files[0]);
drop.ondragover = (event) => { event.preventDefault(); drop.classList.add("over"); };
drop.ondragleave = () => drop.classList.remove("over");
drop.ondrop = (event) => {
  event.preventDefault();
  drop.classList.remove("over");
  if (event.dataTransfer.files[0]) uploadFile(event.dataTransfer.files[0]);
};

async function uploadFile(file) {
  showMessage("");
  if (file.size > MAX_SIZE) return showMessage("Файл больше 5 МБ");
  const form = new FormData();
  form.append("file", file);
  try {
    const uploaded = await api("POST", "/api/files", form);
    const link = document.getElementById("link");
    link.href = link.textContent = location.origin + uploaded.link;
    document.getElementById("result").style.display = "block";
    lastUpload = uploaded.token;
    setBadge(document.getElementById("status"), "pending");
    setTimeout(loadFiles, 2000);
  } catch (error) {
    showMessage("Ошибка загрузки: " + error.message);
  }
  input.value = "";  // чтобы тот же файл можно было выбрать ещё раз
}

document.getElementById("copy").onclick = async (event) => {
  const link = document.getElementById("link");
  try {
    await navigator.clipboard.writeText(link.textContent);
    event.target.textContent = "Скопировано";
    setTimeout(() => { event.target.textContent = "Копировать"; }, 1500);
  } catch (error) {
    getSelection().selectAllChildren(link);
    showMessage("Нажмите Ctrl+C (⌘C), чтобы скопировать ссылку");
  }
};

let lastUpload;


let editing = false;  // пока пользователь вводит новое имя, таблицу не перерисовываем

async function loadFiles() {
  if (editing) return;
  let data;
  try { data = await api("GET", "/api/files"); } catch (error) { showMessage(error.message); return; }
  const tbody = document.getElementById("files");
  if (lastUpload) {
    const uploaded = data.files.find(file => file.token === lastUpload);
    if (uploaded) setBadge(document.getElementById("status"), uploaded.status);
    else document.getElementById("result").style.display = "none";
  }
  tbody.replaceChildren();
  for (const f of data.files) {
    const row = tbody.insertRow();
    const name = row.insertCell();
    name.className = "name";
    const ext = document.createElement("span");
    ext.className = "ext";
    ext.textContent = (f.filename.split(".").pop() || "?").slice(0, 4).toUpperCase();
    name.append(ext, f.filename);
    row.insertCell().textContent = formatSize(f.size);
    setBadge(row.insertCell().appendChild(document.createElement("span")), f.status);
    row.insertCell().textContent = f.downloads;
    row.insertCell().textContent = timeLeft(f.expires_at);
    const actions = row.insertCell();
    actions.className = "actions";
    addButton(actions, "Скачать", () => { location.href = "/" + f.token; }, f.status !== "clean");
    if (rights.includes("PATCH")) addButton(actions, "Переименовать", () => rename(f, name));
    if (rights.includes("PATCH")) addButton(actions, "Продлить на 1 ч", () => change(f.token, { extend: true }));
    if (rights.includes("DELETE")) addButton(actions, "Удалить", (event) => remove(f, event.target));
  }
  document.getElementById("empty").style.display = data.files.length ? "none" : "block";
  document.getElementById("footer").textContent = "Ответила копия: " + data.instance;
}

function setBadge(element, status) {
  element.className = "badge " + status;
  element.textContent = STATUS_TEXT[status];
}

function addButton(cell, text, onClick, disabled = false) {
  const button = document.createElement("button");
  button.textContent = text;
  button.disabled = disabled;
  button.onclick = onClick;
  cell.append(button);
}

function showMessage(text) {
  document.getElementById("message").textContent = text;
}

async function change(token, data) {
  showMessage("");
  try { await api("PATCH", "/api/files/" + token, data); } catch (error) { showMessage(error.message); }
  editing = false;
  loadFiles();
}

function rename(f, cell) {
  editing = true;
  const input = document.createElement("input");
  input.className = "rename";
  input.value = f.filename;
  input.onkeydown = (event) => { if (event.key === "Enter") change(f.token, { filename: input.value }); };
  cell.replaceChildren(input);
  addButton(cell, "Сохранить", () => change(f.token, { filename: input.value }));
  addButton(cell, "Отмена", () => { editing = false; loadFiles(); });
  input.focus();
}

async function remove(f, button) {
  if (!button.dataset.armed) {
    button.dataset.armed = "yes";
    button.textContent = "Точно удалить?";
    button.classList.add("danger");
    return;
  }
  showMessage("");
  try { await api("DELETE", "/api/files/" + f.token); } catch (error) { showMessage(error.message); }
  loadFiles();
}

function formatSize(bytes) {
  if (bytes < 1024) return bytes + " Б";
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " КБ";
  return (bytes / 1024 / 1024).toFixed(1) + " МБ";
}

function timeLeft(expiresAt) {
  const minutes = Math.floor((new Date(expiresAt) - Date.now()) / 60000);
  if (minutes <= 0) return "истёк";
  return minutes < 60 ? minutes + " мин" : Math.floor(minutes / 60) + " ч " + (minutes % 60) + " мин";
}

let rights = [];
async function start() {
  const response = await fetch("/api/me");
  if (response.status === 429) {
    document.getElementById("role").textContent = rateMessage(response);
    return;
  }
  if (response.ok) {
    const me = await response.json();
    rights = me.methods;
    document.getElementById("role").textContent = "Роль: " + me.role;
    if (!rights.includes("POST")) drop.style.display = "none";
  } else {
    document.getElementById("role").textContent = "Вход не выполнен. Проверьте доступ и обновите страницу.";
    return;
  }
  loadFiles();
}
start();
