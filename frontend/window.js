// В одном процессе nginx обновляю окно синхронно, без ожидания ввода-вывода.
function retryAfter(r) {
    // Docker Desktop подставляет один адрес шлюза на двух независимых входах.
    const key = r.variables.server_port + ":" + r.variables.client_ip;
    const now = Date.now();
    const store = ngx.shared.requests;
    const times = JSON.parse(store.get(key) || "[]").filter(t => t > now - 60000);
    if (times.length >= 10) {
        const remaining = Math.ceil((times[0] + 60000 - now) / 1000);
        return String(Math.min(60, remaining));
    }
    times.push(now);
    store.set(key, JSON.stringify(times));
    return "";
}

export default {retryAfter};
