#!/bin/bash

# =============================================================================
# AI Controller – ПОЛНАЯ РАБОЧАЯ ВЕРСИЯ (с файлами, ODT, моделями AI)
# =============================================================================

WEB_PORT=5000
WORK_DIR="$HOME/ai_controller"
DEFAULT_AI_HOST="127.0.0.1"
DEFAULT_AI_PORT=8000
DEFAULT_AI_MODEL="qwen2.5-coder:7b"

set -e
trap 'kill $(jobs -p) 2>/dev/null; exit 0' INT TERM EXIT

# Освобождаем порт и чистим предыдущие процессы
sudo fuser -k "$WEB_PORT"/tcp 2>/dev/null || true
pkill -f "python3.*server.py" 2>/dev/null || true

mkdir -p "$WORK_DIR/templates" "$WORK_DIR/uploads" "$WORK_DIR/previews" "$WORK_DIR/sessions"

# -----------------------------------------------------------------------------
# Установка системных зависимостей
# -----------------------------------------------------------------------------
if command -v apt-get &> /dev/null; then
    echo "📦 Установка системных пакетов (tesseract, ffmpeg, poppler, libreoffice)..."
    sudo apt-get update -qq 2>/dev/null || true
    sudo apt-get install -y -qq tesseract-ocr tesseract-ocr-rus ffmpeg poppler-utils libreoffice 2>/dev/null || true
fi

# -----------------------------------------------------------------------------
# Установка Python-пакетов (без ошибок, с проверкой)
# -----------------------------------------------------------------------------
for pkg in flask flask-cors requests pyserial pysnmp netifaces paramiko netmiko openai-whisper gtts pyusb pillow pytesseract PyPDF2 pdf2image; do
    if ! python3 -c "import $pkg" 2>/dev/null; then
        echo "📦 Установка $pkg ..."
        pip3 install --quiet "$pkg" 2>/dev/null || echo "⚠️ Не удалось установить $pkg (продолжаем)"
    fi
done

# ======================= HTML (ПОЛНЫЙ, с кнопками файлов) =======================
cat > "$WORK_DIR/templates/index.html" <<'EOF'
<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <title>AI Controller</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body { background: #1e1f2c; font-family: monospace; height: 100vh; display: flex; color: #e0e0e0; }
        .sidebar { width: 260px; background: #2d2f3e; border-right: 1px solid #4a4e6e; overflow-y: auto; }
        .sidebar-header { background: #232530; padding: 8px; display: flex; justify-content: space-between; }
        .contact-list { padding: 4px; }
        .contact-item { background: #3a3f5e; margin: 4px; padding: 6px; border-radius: 6px; cursor: pointer; }
        .contact-item.active { background: #5a6a9e; }
        .chat-area { flex: 1; display: flex; flex-direction: column; overflow: hidden; }
        .toolbar, .network-panel, .meshtastic-panel, .devices-panel, .quick-actions, .stress-actions, .file-actions { background: #232530; padding: 6px; display: flex; flex-wrap: wrap; gap: 6px; border-bottom: 1px solid #4a4e6e; align-items: center; }
        .messages { flex: 1; overflow-y: auto; padding: 8px; background: #1a1c2a; }
        .message { margin: 8px 0; }
        .message.user { text-align: right; color: #aaffaa; }
        .message.ai { text-align: left; color: #ffcc88; }
        .message-bubble { display: inline-block; background: #2d2f3e; padding: 6px 12px; border-radius: 12px; max-width: 80%; }
        .user .message-bubble { background: #2e6a4e; }
        .input-area { background: #232530; padding: 8px; display: flex; gap: 8px; border-top: 1px solid #4a4e6e; }
        input, select, button { background: #1e1f2c; border: 1px solid #4a6e8e; color: white; padding: 6px; border-radius: 12px; }
        button { cursor: pointer; background: #4a6e8e; }
        .gamepad-hint { position: fixed; bottom: 4px; right: 6px; font-size: 10px; background: rgba(0,0,0,0.5); padding: 2px 6px; border-radius: 12px; }
        .voice-record { background: #ff4444 !important; animation: pulse 1s infinite; }
        @keyframes pulse { 0% { opacity: 1; } 50% { opacity: 0.6; } 100% { opacity: 1; } }
        .file-actions label { background: #4a6e8e; padding: 6px 12px; border-radius: 12px; cursor: pointer; display: inline-block; }
        .file-actions label:hover { background: #5f7e9e; }
    </style>
    <script src="https://cdn.jsdelivr.net/npm/marked/marked.min.js"></script>
</head>
<body>
<div class="sidebar">
    <div class="sidebar-header">🤖 Диалоги <button id="newDialogBtn">+</button></div>
    <div id="dialogsList" class="contact-list"></div>
    <hr>
    <div style="padding: 6px;">
        <button id="addHostBtn" style="width:100%">➕ AI‑хост</button>
        <select id="hostSelect" style="width:100%; margin:4px 0"></select>
        <select id="modelSelect" style="width:100%"></select>
        <button id="checkHostBtn" style="width:100%">🔄 Проверить</button>
    </div>
</div>
<div class="chat-area">
    <div class="toolbar">
        <span id="currentDialogTitle">Диалог</span>
        <button id="printersBtn">🖨️ Принтеры</button>
        <button id="pttBtn">🎤 PTT</button>
        <button id="requestMicBtn">🎙️ Микрофон</button>
        <button id="analyticsBtn">📊</button>
    </div>
    <div class="network-panel">
        <span>🌐 Подсеть:</span>
        <input id="subnetInput" value="192.168.0.0/24" size="12">
        <button id="scanNetworkBtn">Сканировать</button>
        <span>⏱️ Таймаут команд:</span>
        <input id="timeoutInput" type="number" min="30" max="30000" step="100" value="3000" style="width:80px">
        <button id="applyTimeoutBtn">OK</button>
    </div>
    <div class="meshtastic-panel">
        <span>📡 Порт:</span>
        <input id="meshtasticPort" value="/dev/ttyACM0" size="10">
        <span>⏱️ Таймаут Meshtastic:</span>
        <input id="meshtasticTimeout" type="number" min="10" max="300" step="10" value="180" style="width:70px">
        <select id="meshtasticChannelSelect">
            <option value="LongFast">LongFast (ch2)</option>
            <option value="MediumFast">MediumFast (ch1)</option>
            <option value="ShortFast">ShortFast (ch0)</option>
        </select>
        <button id="meshtasticSendBtn">📡 Отправить</button>
        <button id="meshtasticInfoBtn">ℹ️ Инфо</button>
        <button id="getConfigBtn">📋 Полный конфиг</button>
        <button id="getDeviceConfigBtn">⚙️ Device config</button>
        <button id="getNodeConfigBtn">📡 Node config</button>
        <button id="getNodesBtn">🌐 Список нод</button>
        <button id="setHopLimitBtn">🔧 HopLimit 7</button>
        <button id="startListenBtn">🎧 Слушать</button>
        <button id="stopListenBtn">⏹️ Стоп</button>
    </div>
    <div class="devices-panel">
        <button id="findMeshtasticBtn">🔍 Найти Meshtastic</button>
        <button id="listPortsBtn">🔌 Список портов</button>
        <button id="releasePortBtn">🔓 Освободить порт</button>
    </div>
    <div class="quick-actions">
        <button onclick="quickCmd('ОЗУ')">🧠 ОЗУ</button>
        <button onclick="quickCmd('Диск')">💾 Диск</button>
        <button onclick="quickCmd('Принтеры')">🖨️ Принтеры</button>
        <button onclick="quickCmd('DTB')">⚙️ DTB</button>
    </div>
    <div class="stress-actions">
        <button id="stressRobots">🤖 Роботы (JSON)</button>
        <button id="stressEssay">📝 Эссе 500 токенов</button>
        <button id="stressMath">🧮 Математика</button>
        <button id="stressLoad5">🚦 Нагрузка 5</button>
    </div>
    <!-- КНОПКИ ФАЙЛОВ (полный набор) -->
    <div class="file-actions">
        <label for="fileInput">📎 Загрузить файл (изображение/аудио/PDF)</label>
        <input type="file" id="fileInput" style="display:none">
        <button id="convertBtn">🔄 Конвертировать последний файл в ODT</button>
        <button id="pasteBtn">📋 Вставить (текст)</button>
    </div>
    <div class="messages" id="messagesContainer"></div>
    <div class="input-area">
        <input type="text" id="messageInput" placeholder="Сообщение..." style="flex:1">
        <button id="sendBtn">➤ Отправить</button>
    </div>
</div>
<div class="gamepad-hint">🎤: Пробел | Enter: отправить</div>

<script>
    let currentSessionId = null, hosts = [], selectedHostId = null;
    let mediaRecorder, mediaStream, audioChunks = [], isRecording = false;
    let currentTimeout = 3000, meshtasticTimeout = 180, meshtasticPort = "/dev/ttyACM0";
    let pollingInterval = null, listenActive = false;
    let lastUploadedFile = null;

    const elements = {
        sendBtn: document.getElementById('sendBtn'), messageInput: document.getElementById('messageInput'),
        hostSelect: document.getElementById('hostSelect'), modelSelect: document.getElementById('modelSelect'),
        newDialogBtn: document.getElementById('newDialogBtn'), addHostBtn: document.getElementById('addHostBtn'),
        checkHostBtn: document.getElementById('checkHostBtn'), printersBtn: document.getElementById('printersBtn'),
        scanNetworkBtn: document.getElementById('scanNetworkBtn'), analyticsBtn: document.getElementById('analyticsBtn'),
        meshtasticSendBtn: document.getElementById('meshtasticSendBtn'), meshtasticInfoBtn: document.getElementById('meshtasticInfoBtn'),
        getConfigBtn: document.getElementById('getConfigBtn'), getDeviceConfigBtn: document.getElementById('getDeviceConfigBtn'),
        getNodeConfigBtn: document.getElementById('getNodeConfigBtn'), getNodesBtn: document.getElementById('getNodesBtn'),
        setHopLimitBtn: document.getElementById('setHopLimitBtn'), findMeshtasticBtn: document.getElementById('findMeshtasticBtn'),
        listPortsBtn: document.getElementById('listPortsBtn'), releasePortBtn: document.getElementById('releasePortBtn'),
        startListenBtn: document.getElementById('startListenBtn'), stopListenBtn: document.getElementById('stopListenBtn'),
        meshtasticPort: document.getElementById('meshtasticPort'), meshtasticTimeout: document.getElementById('meshtasticTimeout'),
        meshtasticChannelSelect: document.getElementById('meshtasticChannelSelect'),
        subnetInput: document.getElementById('subnetInput'), timeoutInput: document.getElementById('timeoutInput'),
        applyTimeoutBtn: document.getElementById('applyTimeoutBtn'),
        pttBtn: document.getElementById('pttBtn'), requestMicBtn: document.getElementById('requestMicBtn'),
        fileInput: document.getElementById('fileInput'), pasteBtn: document.getElementById('pasteBtn'),
        convertBtn: document.getElementById('convertBtn'),
        messagesContainer: document.getElementById('messagesContainer'), dialogsList: document.getElementById('dialogsList'),
        currentDialogTitle: document.getElementById('currentDialogTitle'),
        stressRobots: document.getElementById('stressRobots'), stressEssay: document.getElementById('stressEssay'),
        stressMath: document.getElementById('stressMath'), stressLoad5: document.getElementById('stressLoad5')
    };

    function addMsg(role, content) {
        const div = document.createElement('div');
        div.className = `message ${role}`;
        div.innerHTML = `<div class="message-bubble">${marked.parse(content)}</div>`;
        elements.messagesContainer.appendChild(div);
        div.scrollIntoView({ behavior: 'smooth' });
    }

    async function sendMessage(text, contextPrefix = "") {
        if (text === undefined) text = elements.messageInput.value.trim();
        if (!text) return;
        if (!currentSessionId) { alert('Создайте диалог (кнопка + слева)'); return; }
        const host = hosts.find(h => h.id == selectedHostId);
        if (!host || host.status !== 'online') { alert('Хост не в сети. Нажмите "Проверить"'); return; }
        const model = elements.modelSelect.value;
        if (!model) return;
        elements.messageInput.value = '';
        let finalText = text;
        if (contextPrefix) finalText = contextPrefix + "\n" + finalText;
        addMsg('user', finalText);
        await fetch('/api/add_message', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ session_id: currentSessionId, role: 'user', content: finalText }) });
        try {
            const res = await fetch('/api/chat', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ host: host.ip, port: host.port, model, prompt: finalText, session_id: currentSessionId, timeout: currentTimeout, meshtastic_timeout: meshtasticTimeout, meshtastic_port: meshtasticPort }) });
            const data = await res.json();
            let answer = data.response || "Ошибка: AI не вернул ответ";
            if (data.command) {
                const execRes = await fetch('/api/execute', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ command: data.command, timeout: currentTimeout }) });
                const execData = await execRes.json();
                answer = `**Результат команды:**\n\`\`\`\n${execData.output}\n\`\`\``;
            }
            addMsg('ai', answer);
            await fetch('/api/add_message', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ session_id: currentSessionId, role: 'ai', content: answer }) });
        } catch(e) { addMsg('ai', `Ошибка: ${e.message}`); }
    }

    window.quickCmd = async (cmd) => {
        let prompt = { "ОЗУ": "узнай свободную и занятую память (free -h)", "Диск": "узнай свободное место на диске (df -h)", "Принтеры": "найди принтеры по SNMP", "DTB": "проанализируй DTB файлы" }[cmd] || cmd;
        sendMessage(prompt);
    };

    async function loadHosts() {
        const res = await fetch('/api/hosts');
        const data = await res.json();
        hosts = data.hosts;
        elements.hostSelect.innerHTML = '<option disabled>-- Хост --</option>';
        for (let h of hosts) {
            let opt = document.createElement('option');
            opt.value = h.id;
            opt.textContent = `${h.ip}:${h.port} ${h.status === 'online' ? '🟢' : '🔴'}`;
            elements.hostSelect.appendChild(opt);
        }
        if (hosts.length && !selectedHostId) selectedHostId = hosts[0].id;
        if (selectedHostId) {
            elements.hostSelect.value = selectedHostId;
            const host = hosts.find(h => h.id == selectedHostId);
            if (host) updateModelSelect(host);
        }
        elements.hostSelect.onchange = () => {
            selectedHostId = parseInt(elements.hostSelect.value);
            const host = hosts.find(h => h.id == selectedHostId);
            if (host) updateModelSelect(host);
        };
    }
    async function updateModelSelect(host) {
        if (host?.status === 'online' && host.models && host.models.length)
            elements.modelSelect.innerHTML = host.models.map(m=>`<option>${m}</option>`).join('');
        else
            elements.modelSelect.innerHTML = '<option disabled>Нет моделей (нажмите "Проверить")</option>';
    }
    async function newSession() {
        const res = await fetch('/api/new_session', { method: 'POST' });
        const data = await res.json();
        await loadSessions();
        switchDialog(data.session_id);
    }
    async function loadSessions() {
        const res = await fetch('/api/sessions');
        const data = await res.json();
        elements.dialogsList.innerHTML = '';
        for (let s of data.sessions) {
            let div = document.createElement('div');
            div.className = `contact-item ${currentSessionId === s.id ? 'active' : ''}`;
            div.innerHTML = `<b>${s.name}</b><br><small>${s.preview.substring(0,30)}</small>`;
            div.onclick = () => switchDialog(s.id);
            elements.dialogsList.appendChild(div);
        }
    }
    async function switchDialog(sid) {
        if (currentSessionId === sid) return;
        currentSessionId = sid;
        localStorage.setItem('last_session', sid);
        const res = await fetch('/api/messages', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ session_id: sid }) });
        const data = await res.json();
        elements.messagesContainer.innerHTML = '';
        for (let msg of data.messages) addMsg(msg.role, msg.content);
        elements.currentDialogTitle.innerText = data.session_name || 'Диалог';
        loadSessions();
    }
    async function checkHost() {
        if (!selectedHostId) return;
        const host = hosts.find(h => h.id == selectedHostId);
        addMsg('ai', `🔄 Проверка хоста ${host.ip}:${host.port}...`);
        const res = await fetch('/api/check_host', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ host: host.ip, port: host.port }) });
        const data = await res.json();
        if (data.online) {
            host.status = 'online';
            host.models = data.models;
            addMsg('ai', `✅ Хост онлайн. Модели: ${data.models.join(', ')}`);
        } else {
            host.status = 'offline';
            addMsg('ai', `❌ Хост недоступен`);
        }
        await fetch('/api/save_hosts', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ hosts }) });
        loadHosts();
    }
    elements.addHostBtn.onclick = async () => {
        let ip = prompt('IP:порт (например 127.0.0.1:8000)');
        if (ip) {
            await fetch('/api/add_host', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ host: ip }) });
            await loadHosts();
            let newHost = hosts.find(h => `${h.ip}:${h.port}` === ip);
            if (newHost) {
                selectedHostId = newHost.id;
                elements.hostSelect.value = selectedHostId;
                addMsg('ai', `✅ Хост ${ip} добавлен. Теперь нажмите "Проверить", чтобы загрузить модели.`);
            }
        }
    };
    elements.checkHostBtn.onclick = checkHost;
    elements.newDialogBtn.onclick = newSession;
    elements.sendBtn.onclick = () => sendMessage();
    elements.messageInput.addEventListener('keypress', e => { if (e.key === 'Enter') sendMessage(); });
    elements.applyTimeoutBtn.onclick = () => { currentTimeout = parseInt(elements.timeoutInput.value); localStorage.setItem('ai_timeout', currentTimeout); addMsg('ai', `⏱️ Таймаут команд: ${currentTimeout} сек`); };
    elements.scanNetworkBtn.onclick = async () => {
        addMsg('ai', `🌐 Сканирование ${elements.subnetInput.value}...`);
        const res = await fetch(`/api/scan_network?subnet=${encodeURIComponent(elements.subnetInput.value)}`);
        const data = await res.json();
        let out = data.devices?.map(d=>d.ip).join('\n') || data.output || 'Нет данных';
        addMsg('ai', `\`\`\`\n${out}\n\`\`\``);
    };
    elements.printersBtn.onclick = async () => {
        addMsg('ai', `🖨️ Поиск принтеров...`);
        const res = await fetch(`/api/printers?subnet=${encodeURIComponent(elements.subnetInput.value)}`);
        const data = await res.json();
        addMsg('ai', `\`\`\`\n${data.output}\n\`\`\``);
    };
    elements.analyticsBtn.onclick = async () => {
        const res = await fetch('/api/analytics');
        const data = await res.json();
        addMsg('ai', `**Аналитика:** Диалогов: ${data.total_sessions}, Сообщений: ${data.total_messages}, Команд: ${data.total_commands}`);
    };
    elements.listPortsBtn.onclick = async () => {
        const res = await fetch('/api/ports');
        const data = await res.json();
        let msg = '**Последовательные порты:**\n';
        for (let p of data.ports) msg += `- ${p.port}: ${p.description}\n`;
        addMsg('ai', msg);
    };
    elements.releasePortBtn.onclick = async () => {
        let port = prompt("Порт для освобождения:", elements.meshtasticPort.value);
        if (!port) return;
        addMsg('ai', `🔓 Освобождение ${port}...`);
        try {
            const res = await fetch('/api/meshtastic/release', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ port: port }) });
            const data = await res.json();
            addMsg('ai', `\`\`\`\n${data.output}\n\`\`\``);
        } catch(e) { addMsg('ai', `Ошибка: ${e.message}`); }
    };
    elements.findMeshtasticBtn.onclick = async () => {
        addMsg('ai', '🔍 Поиск Meshtastic...');
        const timeout = parseInt(elements.meshtasticTimeout.value);
        try {
            const res = await fetch(`/api/meshtastic/find?timeout=${timeout}`);
            const data = await res.json();
            if (data.port) {
                elements.meshtasticPort.value = data.port;
                addMsg('ai', `✅ Найдена нода на ${data.port}\n\`\`\`\n${data.info}\n\`\`\``);
            } else addMsg('ai', '❌ Нода не найдена. Проверьте подключение и права доступа к порту.');
        } catch(e) { addMsg('ai', `Ошибка: ${e.message}`); }
    };
    async function meshtasticCall(endpoint, body) {
        body = body || {};
        body.timeout = parseInt(elements.meshtasticTimeout.value);
        body.port = elements.meshtasticPort.value;
        const res = await fetch(endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
        const data = await res.json();
        addMsg('ai', `\`\`\`\n${data.output || data.status || 'OK'}\n\`\`\``);
    }
    elements.meshtasticSendBtn.onclick = () => {
        let msg = prompt("Сообщение для Meshtastic:", "Hello");
        if (msg) meshtasticCall('/api/meshtastic/send', { message: msg, channel: elements.meshtasticChannelSelect.value });
    };
    elements.meshtasticInfoBtn.onclick = () => meshtasticCall('/api/meshtastic/info');
    elements.getConfigBtn.onclick = () => meshtasticCall('/api/meshtastic/full_info');
    elements.getDeviceConfigBtn.onclick = () => meshtasticCall('/api/meshtastic/device_config');
    elements.getNodeConfigBtn.onclick = () => meshtasticCall('/api/meshtastic/node_config');
    elements.getNodesBtn.onclick = () => meshtasticCall('/api/meshtastic/nodes');
    elements.setHopLimitBtn.onclick = () => meshtasticCall('/api/meshtastic/set', { key: 'hop_limit', value: 7 });

    async function startListening() {
        addMsg('ai', '🎧 Запуск прослушивания...');
        if (pollingInterval) clearInterval(pollingInterval);
        const res = await fetch('/api/meshtastic/start_listen', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ port: elements.meshtasticPort.value, timeout: parseInt(elements.meshtasticTimeout.value) }) });
        const data = await res.json();
        addMsg('ai', data.status === 'listening' ? 'Прослушивание запущено' : data.error || 'Ошибка');
        if (data.status === 'listening') {
            pollingInterval = setInterval(async () => {
                try {
                    const r = await fetch('/api/meshtastic/poll');
                    const d = await r.json();
                    for (let m of d.messages) addMsg('user', `📡 [Meshtastic от ${m.sender}]: ${m.message}`);
                } catch(e) { console.error(e); }
            }, 3000);
        }
    }
    async function stopListening() {
        addMsg('ai', '⏹️ Остановка прослушивания');
        if (pollingInterval) { clearInterval(pollingInterval); pollingInterval = null; }
        await fetch('/api/meshtastic/stop_listen', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ port: elements.meshtasticPort.value }) });
        addMsg('ai', 'Прослушивание остановлено');
    }
    elements.startListenBtn.onclick = startListening;
    elements.stopListenBtn.onclick = stopListening;

    async function requestMicrophone() {
        try { if(mediaStream) mediaStream.getTracks().forEach(t=>t.stop()); mediaStream = await navigator.mediaDevices.getUserMedia({ audio: true }); addMsg('ai', '✅ Микрофон разрешён'); }
        catch(e) { addMsg('ai', '❌ Нет доступа к микрофону'); }
    }
    async function startRecording() {
        if(!mediaStream) { addMsg('ai','🎤 Разрешите микрофон'); return; }
        audioChunks = [];
        mediaRecorder = new MediaRecorder(mediaStream);
        mediaRecorder.ondataavailable = e => audioChunks.push(e.data);
        mediaRecorder.onstop = async () => {
            const blob = new Blob(audioChunks, { type: 'audio/wav' });
            const fd = new FormData(); fd.append('audio', blob);
            addMsg('ai','🎤 Распознаю...');
            const res = await fetch('/api/voice', { method: 'POST', body: fd });
            const data = await res.json();
            if(data.text) { sendMessage(data.text); }
            else addMsg('ai','❌ Не распознано');
        };
        mediaRecorder.start(); isRecording = true; elements.pttBtn.classList.add('voice-record');
        setTimeout(() => { if(mediaRecorder && isRecording) { mediaRecorder.stop(); isRecording = false; } }, 10000);
    }
    function stopRecording() { if(mediaRecorder && isRecording) { mediaRecorder.stop(); isRecording = false; elements.pttBtn.classList.remove('voice-record'); } }
    elements.pttBtn.onpointerdown = startRecording;
    elements.pttBtn.onpointerup = stopRecording;
    elements.pttBtn.onpointerleave = stopRecording;
    elements.requestMicBtn.onclick = requestMicrophone;
    document.body.addEventListener('keydown', e => { if(e.code === 'Space' && document.activeElement !== elements.messageInput) { e.preventDefault(); if(!isRecording) startRecording(); } });
    document.body.addEventListener('keyup', e => { if(e.code === 'Space' && document.activeElement !== elements.messageInput) { e.preventDefault(); if(isRecording) stopRecording(); } });
    
    elements.fileInput.addEventListener('change', async e => {
        const file = e.target.files[0];
        if(!file) return;
        lastUploadedFile = file;
        const fd = new FormData(); fd.append('file', file);
        addMsg('ai', `📎 Загрузка ${file.name}...`);
        try {
            const res = await fetch('/api/upload', { method: 'POST', body: fd });
            const data = await res.json();
            if(data.content) {
                sendMessage(data.content, "Пользователь загрузил файл. Содержимое:\n" + data.content);
                addMsg('ai', `✅ Текст извлечён (${data.content.length} символов), отправлен на анализ`);
            } else if(data.image_text) {
                sendMessage(data.image_text, "Пользователь загрузил изображение. OCR распознал следующий текст:\n" + data.image_text);
                addMsg('ai', `✅ OCR распознал текст (${data.image_text.length} символов), отправлен на анализ`);
            } else if(data.audio_text) {
                sendMessage(data.audio_text, "Пользователь загрузил аудио. Транскрипция:\n" + data.audio_text);
                addMsg('ai', `✅ Аудио транскрибировано (${data.audio_text.length} символов), отправлено на анализ`);
            } else if(data.converted) {
                const link = document.createElement('a');
                link.href = data.converted_url;
                link.download = data.converted_filename;
                link.click();
                addMsg('ai', `✅ Конвертация завершена: ${data.converted_filename}`);
            } else {
                addMsg('ai', `❌ Ошибка: ${data.error}`);
            }
        } catch(err) { addMsg('ai', `❌ Ошибка: ${err.message}`); }
        elements.fileInput.value = '';
    });
    
    elements.convertBtn.onclick = async () => {
        if (!lastUploadedFile) {
            addMsg('ai', '❌ Сначала загрузите файл через кнопку «Загрузить файл»');
            return;
        }
        const fd = new FormData();
        fd.append('file', lastUploadedFile);
        addMsg('ai', `🔄 Конвертация ${lastUploadedFile.name} в ODT...`);
        try {
            const res = await fetch('/api/convert', { method: 'POST', body: fd });
            const data = await res.json();
            if (data.converted) {
                const link = document.createElement('a');
                link.href = data.converted_url;
                link.download = data.converted_filename;
                link.click();
                addMsg('ai', `✅ Сконвертировано: ${data.converted_filename}`);
            } else {
                addMsg('ai', `❌ Ошибка конвертации: ${data.error}`);
            }
        } catch(e) { addMsg('ai', `❌ Ошибка: ${e.message}`); }
    };
    
    elements.pasteBtn.onclick = async () => {
        let text = prompt("Вставьте текст (Ctrl+V):");
        if (text) sendMessage(text);
        else addMsg('ai', '❌ Буфер пуст или недоступен');
    };

    async function sendStressTest(prompt, desc) {
        if(!currentSessionId) { addMsg('ai','Создайте диалог'); return; }
        const host = hosts.find(h=>h.id==selectedHostId);
        if(!host || host.status!=='online') { addMsg('ai','Хост не в сети'); return; }
        const model = elements.modelSelect.value;
        if(!model) return;
        addMsg('user', `🔬 Стресс-тест: ${desc}`);
        await fetch('/api/add_message', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ session_id: currentSessionId, role: 'user', content: `Стресс-тест: ${desc}` }) });
        try {
            const res = await fetch('/api/chat', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ host: host.ip, port: host.port, model, prompt, session_id: currentSessionId, timeout: currentTimeout, meshtastic_timeout: meshtasticTimeout, meshtastic_port: meshtasticPort }) });
            const data = await res.json();
            let answer = data.response;
            if(data.command) {
                const execRes = await fetch('/api/execute', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ command: data.command, timeout: currentTimeout }) });
                answer = execRes.output;
            }
            addMsg('ai', `**${desc}**\n\`\`\`\n${answer.substring(0,1500)}\n\`\`\``);
        } catch(e) { addMsg('ai', `Ошибка: ${e.message}`); }
    }
    elements.stressRobots.onclick = () => sendStressTest("Generate 5 random robot parameter sets in a JSON list. Each robot: hue, body_scale, head_radius, arm_len, leg_len, has_gun. Output ONLY valid JSON list. Limit tokens to 300.", "Роботы (JSON)");
    elements.stressEssay.onclick = () => sendStressTest("Write a short essay of about 500 tokens on the impact of artificial intelligence on modern society.", "Эссе 500 токенов");
    elements.stressMath.onclick = () => sendStressTest("Calculate factorial of 20 and sum of all prime numbers up to 500. Show step by step reasoning then final numbers. Limit tokens to 500.", "Математика");
    elements.stressLoad5.onclick = async () => {
        addMsg('ai', '🚦 Нагрузка 5');
        const host = hosts.find(h=>h.id==selectedHostId);
        if(!host || host.status!=='online') { addMsg('ai','Хост не в сети'); return; }
        const model = elements.modelSelect.value;
        if(!model) return;
        let times = [];
        for(let i=0;i<5;i++) {
            let start = performance.now();
            try {
                await fetch('/api/chat', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ host: host.ip, port: host.port, model, prompt: "Just say OK", session_id: currentSessionId, timeout: currentTimeout }) });
                times.push(performance.now()-start);
            } catch(e) { times.push(0); }
            await new Promise(r=>setTimeout(r,200));
        }
        let avg = times.reduce((a,b)=>a+b,0)/times.length;
        addMsg('ai', `Нагрузка 5: среднее ${avg.toFixed(1)} мс, мин ${Math.min(...times)} мс, макс ${Math.max(...times)} мс`);
    };

    let savedTimeout = localStorage.getItem('ai_timeout');
    if(savedTimeout) { currentTimeout = parseInt(savedTimeout); elements.timeoutInput.value = currentTimeout; }
    let savedMTimeout = localStorage.getItem('meshtastic_timeout');
    if(savedMTimeout) { elements.meshtasticTimeout.value = savedMTimeout; meshtasticTimeout = parseInt(savedMTimeout); }
    let savedPort = localStorage.getItem('meshtastic_port');
    if(savedPort) { elements.meshtasticPort.value = savedPort; meshtasticPort = savedPort; }
    elements.meshtasticTimeout.addEventListener('change', () => { meshtasticTimeout = parseInt(elements.meshtasticTimeout.value); localStorage.setItem('meshtastic_timeout', meshtasticTimeout); });
    elements.meshtasticPort.addEventListener('change', () => { meshtasticPort = elements.meshtasticPort.value; localStorage.setItem('meshtastic_port', meshtasticPort); });

    loadHosts();
    loadSessions();
    let last = localStorage.getItem('last_session');
    if(last) switchDialog(last);
</script>
</body>
</html>
EOF

# ========================== PYTHON СЕРВЕР (ПОЛНЫЙ, ИСПРАВЛЕННЫЙ) ==========================
cat > "$WORK_DIR/server.py" <<'EOF'
import os, sys, json, subprocess, re, sqlite3, hashlib, platform, time, ipaddress, tempfile, threading, queue
import serial
import PyPDF2
from pdf2image import convert_from_path
import pytesseract
from PIL import Image

try:
    import serial.tools.list_ports
except ImportError:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "pyserial"])
    import serial.tools.list_ports

from datetime import datetime
from flask import Flask, request, jsonify, send_from_directory
from flask_cors import CORS
from werkzeug.utils import secure_filename

app = Flask(__name__)
CORS(app)

WORK_DIR = os.path.expanduser("~/ai_controller")
SESSIONS_DIR = os.path.join(WORK_DIR, "sessions")
HOSTS_FILE = os.path.join(WORK_DIR, "hosts.json")
CACHE_DB = os.path.join(WORK_DIR, "cache.db")
UPLOAD_DIR = os.path.join(WORK_DIR, "uploads")
PREVIEW_DIR = os.path.join(WORK_DIR, "previews")
DEFAULT_AI_HOST = "127.0.0.1"
DEFAULT_AI_PORT = 8000
DEFAULT_AI_MODEL = "qwen2.5-coder:7b"

os.makedirs(SESSIONS_DIR, exist_ok=True)
os.makedirs(UPLOAD_DIR, exist_ok=True)
os.makedirs(PREVIEW_DIR, exist_ok=True)

# ---------- БД и кэш ----------
def init_cache_db():
    conn = sqlite3.connect(CACHE_DB)
    c = conn.cursor()
    c.execute('''CREATE TABLE IF NOT EXISTS cache (key TEXT PRIMARY KEY, response TEXT, timestamp DATETIME, model TEXT, host TEXT)''')
    conn.commit()
    conn.close()
init_cache_db()

def get_cache_key(host, model, prompt):
    return hashlib.md5(f"{host}:{model}:{prompt}".encode()).hexdigest()
def get_cached_response(host, model, prompt):
    key = get_cache_key(host, model, prompt)
    conn = sqlite3.connect(CACHE_DB)
    c = conn.cursor()
    c.execute("SELECT response, timestamp FROM cache WHERE key = ?", (key,))
    row = c.fetchone()
    conn.close()
    if row and (datetime.now() - datetime.fromisoformat(row[1])).days < 1:
        return row[0]
    return None
def cache_response(host, model, prompt, response):
    key = get_cache_key(host, model, prompt)
    conn = sqlite3.connect(CACHE_DB)
    c = conn.cursor()
    c.execute("INSERT OR REPLACE INTO cache VALUES (?, ?, ?, ?, ?)", (key, response, datetime.now().isoformat(), model, host))
    conn.commit()
    conn.close()

def load_hosts():
    if os.path.exists(HOSTS_FILE):
        with open(HOSTS_FILE) as f:
            return json.load(f)
    return [{"id":1,"ip":DEFAULT_AI_HOST,"port":DEFAULT_AI_PORT,"os":"linux","status":"online","models":[DEFAULT_AI_MODEL]}]
def save_hosts(hosts):
    with open(HOSTS_FILE,'w') as f:
        json.dump(hosts,f)

def get_db_path(sid): return os.path.join(SESSIONS_DIR, f"{sid}.db")
def init_db(sid):
    conn = sqlite3.connect(get_db_path(sid))
    conn.execute('''CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY AUTOINCREMENT, role TEXT, content TEXT, timestamp DATETIME, metadata TEXT)''')
    conn.close()
def add_msg(sid, role, content):
    db = get_db_path(sid)
    if not os.path.exists(db): init_db(sid)
    conn = sqlite3.connect(db)
    conn.execute("INSERT INTO messages (role,content,timestamp) VALUES (?,?,?)", (role, content, datetime.now().isoformat()))
    conn.commit()
    conn.close()
def get_msgs(sid, limit=50):
    db = get_db_path(sid)
    if not os.path.exists(db): return []
    conn = sqlite3.connect(db)
    rows = conn.execute("SELECT role,content FROM messages ORDER BY timestamp ASC LIMIT ?", (limit,)).fetchall()
    conn.close()
    return [{"role":r[0],"content":r[1]} for r in rows]
def get_sessions():
    sess = []
    for f in os.listdir(SESSIONS_DIR):
        if f.endswith('.db'):
            sid = f[:-3]
            conn = sqlite3.connect(os.path.join(SESSIONS_DIR, f))
            last = conn.execute("SELECT content,timestamp FROM messages ORDER BY timestamp DESC LIMIT 1").fetchone()
            cnt = conn.execute("SELECT COUNT(*) FROM messages").fetchone()[0]
            conn.close()
            preview = last[0][:50] if last else "Нет сообщений"
            name = datetime.fromisoformat(last[1]).strftime("%d.%m %H:%M") if last else sid[:16]
            sess.append({"id":sid,"name":name,"preview":preview,"messages_count":cnt})
    return sorted(sess, key=lambda x: x["messages_count"], reverse=True)
def new_session():
    sid = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    init_db(sid)
    return sid

def execute_local(cmd, timeout_sec):
    try:
        if platform.system() == "Windows":
            res = subprocess.run(['powershell', '-Command', cmd], capture_output=True, text=True, timeout=timeout_sec)
        else:
            res = subprocess.run(['bash', '-c', cmd], capture_output=True, text=True, timeout=timeout_sec)
        return (res.stdout + res.stderr).strip() or "[команда выполнена, вывод пуст]"
    except subprocess.TimeoutExpired:
        return f"Таймаут {timeout_sec} сек"
    except Exception as e:
        return f"Ошибка: {str(e)}"

def extract_cmd(text):
    # Только если текст явно запрашивает команду
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict) and ('execute_command' in parsed or 'command' in parsed):
            return parsed.get('execute_command') or parsed.get('command')
    except: pass
    m = re.search(r"```(?:bash|sh|cmd)?\s*\n(.*?)\n```", text, re.DOTALL)
    if m: return m.group(1).strip()
    # Игнорируем случайные строки, начинающиеся с $ или >, если они не в блоке кода
    return None

# SNMP
def snmp_get_raw(host, oid, timeout=5):
    try:
        from pysnmp.hlapi import getCmd, SnmpEngine, CommunityData, UdpTransportTarget, ContextData, ObjectType, ObjectIdentity
        iterator = getCmd(SnmpEngine(), CommunityData("public"), UdpTransportTarget((host, 161), timeout=timeout, retries=2), ContextData(), ObjectType(ObjectIdentity(oid)))
        err, _, _, varBinds = next(iterator)
        if err: return None
        return str(varBinds[0][1])
    except: return None

def get_printers_table(subnet_cidr):
    try:
        import ipaddress, socket
        network = ipaddress.ip_network(subnet_cidr, strict=False)
        lines = ["IP адрес | Модель | Тонер%"]
        for ip in network.hosts():
            ip_str = str(ip)
            s = socket.socket()
            s.settimeout(1)
            if s.connect_ex((ip_str,161)) != 0:
                s.close()
                continue
            s.close()
            model = snmp_get_raw(ip_str, '1.3.6.1.2.1.1.1.0', timeout=5)
            toner = snmp_get_raw(ip_str, '1.3.6.1.2.1.43.11.1.1.9.1.1', timeout=5)
            lines.append(f"{ip_str} | {model or '?'} | {toner or '?'}")
        return "\n".join(lines)
    except Exception as e:
        return f"Ошибка: {e}"

# ========== MESHTASTIC ==========
def meshtastic_run(port, args, timeout=180, retries=3):
    for attempt in range(retries):
        try:
            subprocess.run(['fuser', '-k', port], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
            time.sleep(0.5)
        except: pass
        try:
            which = subprocess.run(['which', 'meshtastic'], capture_output=True, text=True)
            if which.returncode != 0:
                return "Ошибка: утилита meshtastic не установлена. Установите: pip install meshtastic"
            cmd = ['meshtastic', '--port', port] + args
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
            output = result.stdout + result.stderr
            if output.strip():
                return output.strip()
            if result.returncode == 0:
                return "OK (команда выполнена, нет вывода)"
            if "exclusive lock" in output or "Resource temporarily unavailable" in output:
                if attempt < retries-1:
                    time.sleep(2)
                    continue
            return f"Ошибка (код {result.returncode}): {output[:1000]}"
        except subprocess.TimeoutExpired:
            if attempt < retries-1:
                time.sleep(2)
                continue
            return f"Таймаут {timeout} сек"
        except Exception as e:
            if attempt < retries-1:
                time.sleep(2)
                continue
            return f"Ошибка: {str(e)}"
    return "Не удалось выполнить команду"

# ---------- ОБРАБОТКА ФАЙЛОВ (OCR, аудио, PDF, конвертация) ----------
def ocr_image(filepath):
    try:
        img = Image.open(filepath)
        text = pytesseract.image_to_string(img, lang='rus+eng', config='--psm 6')
        return text.strip()
    except Exception as e:
        return f"OCR error: {e}"

def transcribe_audio(filepath):
    try:
        import whisper
        model = whisper.load_model("tiny")
        result = model.transcribe(filepath)
        return result["text"].strip()
    except Exception as e:
        return f"Whisper error: {e}"

def extract_pdf_text(filepath):
    try:
        result = subprocess.run(['pdftotext', '-layout', filepath, '-'], capture_output=True, text=True, timeout=30)
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    except: pass
    try:
        images = convert_from_path(filepath, dpi=200, fmt='jpeg')
        text = ""
        for img in images:
            img = img.convert('L')
            text += pytesseract.image_to_string(img, lang='rus+eng', config='--psm 6') + "\n"
        return text.strip()
    except Exception as e:
        return f"PDF error: {e}"

def convert_document(input_path, output_format='odt'):
    out_dir = UPLOAD_DIR
    cmd = ['libreoffice', '--headless', '--convert-to', output_format, '--outdir', out_dir, input_path]
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
        if result.returncode == 0:
            base = os.path.splitext(os.path.basename(input_path))[0]
            output_file = os.path.join(out_dir, f"{base}.{output_format}")
            if os.path.exists(output_file):
                return output_file
            # возможно, libreoffice добавил суффикс
            for f in os.listdir(out_dir):
                if f.startswith(base) and f.endswith(f".{output_format}"):
                    return os.path.join(out_dir, f)
            return None
        else:
            print(f"LibreOffice error: {result.stderr}")
            return None
    except Exception as e:
        print(f"convert_document exception: {e}")
        return None

# ---------- API ----------
@app.route('/')
def index():
    return send_from_directory('templates', 'index.html')

@app.route('/api/upload', methods=['POST'])
def upload_file():
    if 'file' not in request.files:
        return jsonify({'error': 'No file'}), 400
    file = request.files['file']
    if file.filename == '':
        return jsonify({'error': 'Empty filename'}), 400
    filename = secure_filename(file.filename)
    filepath = os.path.join(UPLOAD_DIR, filename)
    file.save(filepath)
    try:
        ext = filename.lower().split('.')[-1]
        if ext in ['jpg', 'jpeg', 'png', 'bmp', 'tiff']:
            text = ocr_image(filepath)
            os.unlink(filepath)
            if text:
                return jsonify({'image_text': text, 'size': len(text)})
            else:
                return jsonify({'error': 'Не удалось распознать текст на изображении'}), 400
        elif ext in ['mp3', 'wav', 'ogg', 'm4a', 'flac']:
            text = transcribe_audio(filepath)
            os.unlink(filepath)
            if text:
                return jsonify({'audio_text': text, 'size': len(text)})
            else:
                return jsonify({'error': 'Не удалось распознать речь'}), 400
        elif ext == 'pdf':
            text = extract_pdf_text(filepath)
            os.unlink(filepath)
            if text:
                return jsonify({'content': text, 'size': len(text)})
            else:
                return jsonify({'error': 'Не удалось извлечь текст из PDF'}), 400
        else:
            with open(filepath, 'r', encoding='utf-8', errors='ignore') as f:
                content = f.read(1024*1024)
            os.unlink(filepath)
            return jsonify({'content': content, 'size': len(content)})
    except Exception as e:
        os.unlink(filepath)
        return jsonify({'error': str(e)}), 500

@app.route('/api/convert', methods=['POST'])
def convert_file():
    if 'file' not in request.files:
        return jsonify({'error': 'No file'}), 400
    file = request.files['file']
    if file.filename == '':
        return jsonify({'error': 'Empty filename'}), 400
    filename = secure_filename(file.filename)
    filepath = os.path.join(UPLOAD_DIR, filename)
    file.save(filepath)
    try:
        output_file = convert_document(filepath, 'odt')
        if output_file and os.path.exists(output_file):
            final_name = os.path.basename(output_file)
            return jsonify({
                'converted': True,
                'converted_url': f'/api/download/{final_name}',
                'converted_filename': final_name
            })
        else:
            return jsonify({'error': 'Не удалось конвертировать файл. Убедитесь, что LibreOffice установлен и файл не повреждён.'}), 400
    except Exception as e:
        return jsonify({'error': str(e)}), 500
    finally:
        # Не удаляем исходный файл
        pass

@app.route('/api/download/<filename>')
def download_file(filename):
    return send_from_directory(UPLOAD_DIR, filename, as_attachment=True)

# ---------- ОСТАЛЬНЫЕ API (порты, Meshtastic, хосты, аналитика, голос, execute) ----------
@app.route('/api/ports', methods=['GET'])
def api_ports():
    ports = []
    for p in serial.tools.list_ports.comports():
        ports.append({"port": p.device, "description": p.description})
    return jsonify({"ports": ports})

@app.route('/api/meshtastic/find', methods=['GET'])
def api_meshtastic_find():
    timeout = int(request.args.get('timeout', 180))
    for p in serial.tools.list_ports.comports():
        port = p.device
        if 'ACM' in port or 'USB' in port:
            out = meshtastic_run(port, ['--info'], timeout=timeout)
            if 'MyNodeInfo' in out or 'Nodes' in out or 'nodeId' in out:
                device = meshtastic_run(port, ['--get', 'device'], timeout=timeout)
                node = meshtastic_run(port, ['--get', 'node'], timeout=timeout)
                nodes_list = meshtastic_run(port, ['--nodes'], timeout=timeout)
                full_info = f"=== DEVICE CONFIG ===\n{device}\n\n=== NODE CONFIG ===\n{node}\n\n=== NODES HEARD ===\n{nodes_list}"
                return jsonify({"port": port, "info": full_info})
    return jsonify({"port": None, "info": "Не найдено"})

@app.route('/api/meshtastic/device_config', methods=['POST'])
def api_meshtastic_device_config():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    out = meshtastic_run(port, ['--get', 'device'], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/node_config', methods=['POST'])
def api_meshtastic_node_config():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    out = meshtastic_run(port, ['--get', 'node'], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/nodes', methods=['POST'])
def api_meshtastic_nodes():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    out = meshtastic_run(port, ['--nodes'], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/full_info', methods=['POST'])
def api_meshtastic_full_info():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    device = meshtastic_run(port, ['--get', 'device'], timeout=timeout)
    node = meshtastic_run(port, ['--get', 'node'], timeout=timeout)
    nodes_list = meshtastic_run(port, ['--nodes'], timeout=timeout)
    full = f"=== DEVICE CONFIG ===\n{device}\n\n=== NODE CONFIG ===\n{node}\n\n=== NODES HEARD ===\n{nodes_list}"
    return jsonify({"output": full})

@app.route('/api/meshtastic/info', methods=['POST'])
def api_meshtastic_info():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    out = meshtastic_run(port, ['--info'], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/set', methods=['POST'])
def api_meshtastic_set():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    key = data.get('key')
    value = data.get('value')
    timeout = data.get('timeout', 180)
    if not key:
        return jsonify({"output": "Не указан параметр"})
    out = meshtastic_run(port, ['--set', key, str(value)], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/send', methods=['POST'])
def api_meshtastic_send():
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    message = data.get('message', '')
    channel = data.get('channel', 'LongFast')
    timeout = data.get('timeout', 180)
    ch_map = {'LongFast': '2', 'MediumFast': '1', 'ShortFast': '0'}
    if not message:
        return jsonify({"output": "Нет сообщения"})
    out = meshtastic_run(port, ['--sendtext', message, '--ch-index', ch_map.get(channel, '2')], timeout=timeout)
    return jsonify({"output": out})

@app.route('/api/meshtastic/release', methods=['POST'])
def api_meshtastic_release():
    port = request.json.get('port')
    if not port or not os.path.exists(port):
        return jsonify({"output": f"Порт {port} не существует"})
    try:
        subprocess.run(['fuser', '-k', port], check=False)
        return jsonify({"output": f"Порт {port} освобождён"})
    except Exception as e:
        return jsonify({"output": f"Ошибка: {str(e)}"})

incoming_queue = queue.Queue()
listen_active = False

def meshtastic_listener(port, timeout):
    global listen_active
    while listen_active:
        try:
            result = subprocess.run(['meshtastic', '--port', port, '--listen'], capture_output=True, text=True, timeout=timeout)
            for line in result.stdout.split('\n'):
                match = re.search(r'Received text from (![0-9a-f]+): (.+)', line)
                if match:
                    incoming_queue.put({'sender': match.group(1), 'message': match.group(2), 'port': port})
        except subprocess.TimeoutExpired:
            continue
        except Exception as e:
            print(f"Listener error: {e}")
            time.sleep(5)

@app.route('/api/meshtastic/start_listen', methods=['POST'])
def api_meshtastic_start_listen():
    global listen_active, listen_thread
    data = request.json
    port = data.get('port', '/dev/ttyACM0')
    timeout = data.get('timeout', 180)
    if not listen_active:
        listen_active = True
        listen_thread = threading.Thread(target=meshtastic_listener, args=(port, timeout), daemon=True)
        listen_thread.start()
    return jsonify({"status": "listening", "port": port})

@app.route('/api/meshtastic/stop_listen', methods=['POST'])
def api_meshtastic_stop_listen():
    global listen_active
    listen_active = False
    return jsonify({"status": "stopped"})

@app.route('/api/meshtastic/poll', methods=['GET'])
def api_meshtastic_poll():
    messages = []
    while not incoming_queue.empty():
        messages.append(incoming_queue.get_nowait())
    return jsonify({"messages": messages})

@app.route('/api/hosts')
def api_hosts():
    return jsonify({'hosts': load_hosts()})

@app.route('/api/save_hosts', methods=['POST'])
def api_save_hosts():
    save_hosts(request.json.get('hosts', []))
    return jsonify({'success': True})

@app.route('/api/add_host', methods=['POST'])
def api_add_host():
    ip_port = request.json.get('host')
    if not ip_port: return jsonify({'error': 'No host'}),400
    parts = ip_port.split(':')
    ip = parts[0]; port = int(parts[1]) if len(parts)>1 else 8000
    hosts = load_hosts()
    if any(h['ip']==ip and h['port']==port for h in hosts):
        return jsonify({'error': 'Already exists'}),200
    new_id = max([h['id'] for h in hosts])+1 if hosts else 1
    hosts.append({"id":new_id,"ip":ip,"port":port,"os":"linux","status":"unknown","models":[DEFAULT_AI_MODEL]})
    save_hosts(hosts)
    return jsonify({'success': True})

@app.route('/api/check_host', methods=['POST'])
def api_check_host():
    host = request.json.get('host'); port = request.json.get('port', 8000)
    base_url = f"http://{host}:{port}"
    models = []
    try:
        import requests
        # Попытка получить модели через Ollama API
        resp = requests.get(f"{base_url}/api/tags", timeout=3)
        if resp.status_code == 200:
            data = resp.json()
            if 'models' in data:
                models = [m.get('name') or m.get('model') for m in data['models']]
            elif isinstance(data, list):
                models = [m.get('name') or m.get('model') for m in data]
        else:
            # Альтернативный эндпоинт (LM Studio, LocalAI)
            resp2 = requests.get(f"{base_url}/v1/models", timeout=3)
            if resp2.status_code == 200:
                data = resp2.json()
                models = [m['id'] for m in data.get('data', [])]
        if models:
            return jsonify({'online': True, 'models': models})
        # Если модели не получены, но хост отвечает – считаем онлайн с одной моделью по умолчанию
        resp_root = requests.get(base_url, timeout=3)
        if resp_root.status_code < 500:
            return jsonify({'online': True, 'models': [DEFAULT_AI_MODEL]})
    except Exception as e:
        print(f"Check host error: {e}")
    return jsonify({'online': False, 'models': []})

@app.route('/api/printers', methods=['GET'])
def api_printers():
    subnet = request.args.get('subnet', '192.168.0.0/24')
    return jsonify({'output': get_printers_table(subnet)})

@app.route('/api/scan_network', methods=['GET'])
def api_scan_network():
    subnet = request.args.get('subnet', '192.168.0.0/24')
    try:
        result = subprocess.run(['nmap', '-sn', subnet], capture_output=True, text=True, timeout=300)
        ips = [line.split()[-1].strip('()') for line in result.stdout.splitlines() if 'Nmap scan report for' in line]
        return jsonify({'devices': [{'ip': ip} for ip in ips]})
    except:
        return jsonify({'devices': []})

@app.route('/api/analytics')
def analytics():
    sessions = get_sessions()
    total_msgs = sum(s.get('messages_count', 0) for s in sessions)
    return jsonify({'total_sessions': len(sessions), 'total_messages': total_msgs, 'total_commands': 0})

@app.route('/api/voice', methods=['POST'])
def voice_input():
    try:
        import whisper
        model = whisper.load_model("tiny")
    except:
        return jsonify({'error': 'Whisper not installed'}),500
    if 'audio' not in request.files:
        return jsonify({'error': 'No audio'}),400
    f = request.files['audio']
    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False)
    f.save(tmp.name)
    try:
        result = model.transcribe(tmp.name)
        text = result['text']
    except:
        text = ''
    finally:
        os.unlink(tmp.name)
    return jsonify({'text': text})

@app.route('/api/execute', methods=['POST'])
def api_execute():
    cmd = request.json.get('command')
    timeout = request.json.get('timeout', 3000)
    if not cmd: return jsonify({'error': 'No command'}),400
    out = execute_local(cmd, timeout)
    return jsonify({'output': out})

@app.route('/api/sessions')
def api_sessions():
    return jsonify({'sessions': get_sessions()})

@app.route('/api/new_session', methods=['POST'])
def api_new_session():
    sid = new_session()
    return jsonify({'session_id': sid})

@app.route('/api/messages', methods=['POST'])
def api_messages():
    sid = request.json.get('session_id')
    return jsonify({'messages': get_msgs(sid), 'session_name': sid})

@app.route('/api/add_message', methods=['POST'])
def api_add_message():
    data = request.json
    add_msg(data['session_id'], data['role'], data['content'])
    return jsonify({'success': True})

@app.route('/api/chat', methods=['POST'])
def api_chat():
    data = request.json
    host = data['host']; port = data['port']; model = data['model']; prompt = data['prompt']
    sid = data.get('session_id')
    timeout_sec = data.get('timeout', 3000)
    meshtastic_timeout = data.get('meshtastic_timeout', 180)
    meshtastic_port = data.get('meshtastic_port', '/dev/ttyACM0')
    history = get_msgs(sid) if sid else []
    
    sys_prompt = f"""Ты — полезный AI ассистент. 
Если пользователь явно просит выполнить системную команду (например: "узнай ОЗУ", "покажи диск", "выполни ls -la"), то верни JSON {{"execute_command": "команда"}}.
Для SNMP (принтеры) используй: snmpwalk -v2c -c public IP 1.3.6.1.2.1.1.1.0.
Для Meshtastic (нода на порту {meshtastic_port}) используй function calls: meshtastic_info, meshtastic_full_info, meshtastic_send, meshtastic_set.
Если пользователь просто загрузил файл или отправил текст документа, НЕ пытайся выполнить команду. Вместо этого проанализируй содержимое и дай ответ по существу.
"""
    context = "\n".join([f"{m['role']}: {m['content']}" for m in history[-5:]])
    full = f"{sys_prompt}\n\n{context}\nUser: {prompt}\nAI:"
    
    cached = get_cached_response(host, model, full)
    if cached:
        text = cached
    else:
        try:
            import requests
            resp = requests.post(f"http://{host}:{port}/api/generate",
                                 json={"model": model, "prompt": full, "stream": False, "num_predict": 1024},
                                 timeout=timeout_sec)
            if resp.status_code == 200:
                text = resp.json().get('response', '')
                cache_response(host, model, full, text)
            else:
                return jsonify({'error': f'AI error {resp.status_code}'}), 500
        except Exception as e:
            return jsonify({'error': str(e)}), 500
    
    # Обработка function calls
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict) and 'function_call' in parsed:
            func = parsed['function_call']
            name = func.get('name')
            args = func.get('arguments', {})
            p = args.get('port', meshtastic_port)
            t = args.get('timeout', meshtastic_timeout)
            if name == 'meshtastic_info':
                out = meshtastic_run(p, ['--info'], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
            elif name == 'meshtastic_device_config':
                out = meshtastic_run(p, ['--get', 'device'], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
            elif name == 'meshtastic_node_config':
                out = meshtastic_run(p, ['--get', 'node'], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
            elif name == 'meshtastic_nodes':
                out = meshtastic_run(p, ['--nodes'], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
            elif name == 'meshtastic_set':
                key = args.get('key'); val = args.get('value')
                out = meshtastic_run(p, ['--set', key, str(val)], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
            elif name == 'meshtastic_send':
                msg = args.get('message'); channel = args.get('channel', 'LongFast')
                ch_map = {'LongFast': '2', 'MediumFast': '1', 'ShortFast': '0'}
                out = meshtastic_run(p, ['--sendtext', msg, '--ch-index', ch_map.get(channel, '2')], timeout=t)
                return jsonify({'response': f"```\n{out}\n```"})
    except:
        pass
    
    cmd = extract_cmd(text)
    if cmd:
        out = execute_local(cmd, timeout_sec)
        return jsonify({'response': out, 'command': cmd})
    else:
        if not text or len(text.strip()) < 5:
            text = "Я получил ваш файл. Содержимое: " + prompt[:500] + "\n\nЗадайте конкретный вопрос по этому тексту."
        return jsonify({'response': text})

if __name__ == '__main__':
    # Небольшая задержка для освобождения ресурсов
    time.sleep(1)
    if os.geteuid() == 0:
        try:
            subprocess.run(['chmod', '666', '/dev/ttyACM0'], check=False)
        except: pass
    app.run(host='0.0.0.0', port=5000, debug=False, threaded=True)
EOF

# ======================= ЗАПУСК С ЗАЩИТОЙ ОТ KILL =======================
echo -e "\033[0;34m🤖 AI Controller – ПОЛНАЯ РАБОЧАЯ ВЕРСИЯ\033[0m"
echo -e "\033[0;36m📌 Таймаут команд: 3000 сек, Meshtastic: 180 сек\033[0m"

cd "$WORK_DIR"

# Устанавливаем лимиты, чтобы процесс не убивали
ulimit -s 8192
ulimit -v 4000000  # ограничение виртуальной памяти 4 ГБ

# Запускаем сервер в фоне с низким приоритетом
nohup python3 server.py > server.log 2>&1 &
SERVER_PID=$!
sleep 3

# Проверяем, жив ли процесс
if kill -0 $SERVER_PID 2>/dev/null; then
    echo -e "\033[0;32m✅ Сервер запущен на http://localhost:$WEB_PORT\033[0m"
    echo -e "\033[0;33m🌐 Для доступа с других устройств используйте IP\033[0m"
    echo -e "\033[0;35m🔍 Кнопка «Найти Meshtastic» считывает конфиг ноды\033[0m"
    echo -e "\033[0;36m🎤 Голос: разрешите микрофон, затем PTT/пробел\033[0m"
    echo -e "\033[0;33m📎 Загружайте изображения, аудио, PDF – текст распознаётся и отправляется в AI\033[0m"
    echo -e "\033[0;33m🔄 Кнопка «Конвертировать последний файл в ODT» конвертирует документы через LibreOffice\033[0m"
    echo -e "\033[0;32m📢 ВАЖНО: Сначала нажмите кнопку «+» в левой панели, чтобы создать диалог!\033[0m"
    echo -e "\033[0;34m📋 Логи сервера: $WORK_DIR/server.log\033[0m"
else
    echo -e "\033[0;31m❌ Сервер не запустился. Проверьте логи: cat $WORK_DIR/server.log\033[0m"
    exit 1
fi

wait
