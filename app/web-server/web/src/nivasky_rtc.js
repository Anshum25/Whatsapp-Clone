// Shared with the Android call activity. Signaling is authenticated by the host.
// Only session descriptions cross the server. Media uses WebRTC directly, or an
// encrypted TURN relay when the devices cannot reach each other.
(() => {
    let active = false;
    const native = window.NivaskyHost;
    const pending = new Map();
    let sequence = 0;
    const request = (data) => new Promise((resolve, reject) => {
        const id = ++sequence;
        pending.set(id, {resolve, reject});
        native.request(id, JSON.stringify(data));
    });
    window.nvReply = (id, data) => {
        const p = pending.get(id);
        pending.delete(id);
        if (p) {
            if (data.result === "success") p.resolve(data);
            else p.reject(new Error(data.msg || "Could not connect"));
        }
    };
    function node(tag, parent, label) {
        const el = document.createElement(tag);
        if (label) el.textContent = label;
        parent.append(el);
        return el;
    }
    async function start(initial, send) {
        if (active) return;
        active = true;
        let id = initial.id;
        let stream, timer, closing = false, waiting = false;
        const peers = new Map();
        const panel = node("section", document.body);
        panel.setAttribute("role", "dialog");
        panel.setAttribute("aria-label", "NIVASKY call");
        panel.style.cssText = "position:fixed;inset:0;z-index:2147483647;background:#0b272b;color:white;display:flex;flex-direction:column;align-items:center;gap:14px;padding:32px 12px;font:16px system-ui;text-align:center;box-sizing:border-box";
        node("strong", panel, "N I V A S K Y").style.color = "#65e2be";
        const heading = node("div", panel, initial.name || (initial.video ? "Video call" : "Voice call"));
        heading.style.fontSize = "24px";
        const status = node("div", panel, "Preparing your microphone…");
        const grid = node("div", panel);
        grid.style.cssText = "flex:1;min-height:0;display:grid;grid-template-columns:repeat(auto-fit,minmax(min(155px,100%),1fr));gap:6px;width:100%;overflow:auto";
        const tools = node("div", panel);
        tools.style.cssText = "display:flex;flex-wrap:wrap;justify-content:center;gap:10px";
        function button(label, action, danger = false) {
            const btn = node("button", tools, label);
            btn.style.cssText = "padding:14px 18px;border:none;border-radius:40px;font:600 15px system-ui;cursor:pointer;color:white;background:" + (danger ? "#c23c4b" : "#11776e");
            btn.onclick = () => action(btn);
        }
        function tile(name, local) {
            const box = node("div", grid);
            box.style.cssText = "position:relative;min-height:114px;border-radius:20px;overflow:hidden;background:#173c40;display:grid;place-items:center";
            const video = node("video", box);
            video.autoplay = video.playsInline = true;
            video.muted = local;
            video.style.cssText = "position:absolute;width:100%;height:100%;object-fit:cover;inset:0";
            const tag = node("span", box, name);
            tag.style.cssText = "position:relative;background:#092629bb;padding:7px 12px;border-radius:14px;align-self:" + (initial.video ? "end" : "center");
            return {box, video};
        }
        const rpc = (op, args = {}) => send({op, id, ...args});
        function cleanup() {
            clearTimeout(timer);
            stream?.getTracks().forEach(track => track.stop());
            for (const {pc} of peers.values()) pc.close();
            peers.clear();
            window.removeEventListener("pagehide", leave);
        }
        function finish(reason) {
            if (closing) return;
            closing = true;
            cleanup();
            status.textContent = reason;
            tools.replaceChildren();
            grid.replaceChildren();
            const close = () => {
                if (!panel.isConnected) return;
                panel.remove();
                active = false;
                native?.close();
            };
            button("Close", close);
            setTimeout(close, 3500);
        }
        function leave() {
            if (closing) return;
            if (id) rpc(waiting ? "decline" : "leave").catch(() => {});
            finish("Call ended");
        }
        window.nvHangup = leave;
        window.addEventListener("pagehide", leave);
        button("End call", leave, true);
        async function openMedia() {
            const audio = {echoCancellation:true, noiseSuppression:true};
            const video = {facingMode:"user", width:{ideal:640}, height:{ideal:480}};
            try {
                if (initial.video) {
                    try {
                        return await navigator.mediaDevices.getUserMedia({audio, video});
                    } catch (error) {
                        // Without a usable camera, join with sound and still see the others.
                        if (!["NotFoundError", "NotReadableError"].includes(error.name)) throw error;
                    }
                }
                return await navigator.mediaDevices.getUserMedia({audio, video:false});
            } catch (error) {
                const reasons = {
                    NotAllowedError: "Allow the microphone and camera for this site, then call again.",
                    NotFoundError: "No microphone was found on this device.",
                    NotReadableError: "Another app is using the microphone.",
                };
                throw new Error(reasons[error.name] || error.message, {cause: error});
            }
        }
        // A description stays queued until the server accepts it, so that one lost
        // request does not leave the other device waiting forever.
        async function flush(peer, item) {
            if (closing || !item.unsent) return;
            await rpc("signal", {peer, description: item.unsent});
            item.unsent = undefined;
        }
        async function describe(peer, item, desc) {
            const {pc} = item;
            await pc.setLocalDescription(desc);
            if (pc.iceGatheringState !== "complete") {
                await new Promise(resolve => {
                    const t = setTimeout(resolve, 3500);
                    pc.onicegatheringstatechange = () => {
                        if (pc.iceGatheringState === "complete") { clearTimeout(t); resolve(); }
                    };
                });
            }
            if (pc.localDescription) item.unsent = pc.localDescription.toJSON();
            await flush(peer, item);
        }
        async function update(room) {
            if (closing) return;
            if (room.ended) { finish("Call ended or unavailable"); return; }
            for (const [peer, item] of peers) {
                if (!(peer in room.peers)) {
                    item.pc.close();
                    item.box.remove();
                    peers.delete(peer);
                }
            }
            const names = Object.values(room.peers);
            if (names.length) heading.textContent = room.title || names.join(", ");
            status.textContent = names.length ? "Connecting…" : "Ringing…";
            await Promise.all(Object.entries(room.peers).map(async ([peer, name]) => {
                if (!peers.has(peer)) {
                    const pc = new RTCPeerConnection({iceServers: room.ice_servers || []});
                    const {box,video} = tile(name, false);
                    const item = {pc, box};
                    peers.set(peer, item);
                    pc.ontrack = event => {
                        video.srcObject = event.streams[0];
                        video.play().catch(() => button("Play audio", () => video.play()));
                    };
                    stream.getTracks().forEach(track => pc.addTrack(track, stream));
                    if (+room.me < +peer) {
                        if (initial.video && !stream.getVideoTracks().length) pc.addTransceiver("video", {direction:"recvonly"});
                        await describe(peer, item, await pc.createOffer());
                    }
                }
                const item = peers.get(peer);
                const {pc} = item;
                await flush(peer, item);
                const signal = room.signals[peer];
                if (signal && !pc.remoteDescription) {
                    await pc.setRemoteDescription(signal);
                    if (signal.type === "offer") await describe(peer, item, await pc.createAnswer());
                }
            }));
            const states = [...peers.values()].map(({pc}) => pc.connectionState);
            if (states.includes("connected")) status.textContent = "Connected · " + (1 + states.filter(s => s === "connected").length) + " participants";
            else if (states.includes("failed")) status.textContent = "Cannot reach the other device. A network may be blocking calls.";
            if (!closing) timer = setTimeout(() => poll(), states.length && states.every(s => s === "connected") ? 2400 : 850);
        }
        let errors = 0;
        async function poll(room) {
            try { await update(room || await rpc("poll")); errors = 0; }
            catch (error) {
                if (closing) return;
                if (++errors > 4) { leave(); return; }
                status.textContent = "Reconnecting…";
                timer = setTimeout(() => poll(), 1500);
            }
        }
        try {
            waiting = initial.op === "answer";
            if (!navigator.mediaDevices?.getUserMedia) throw new Error("Calls require HTTPS or the Android app.");
            stream = await openMedia();
            if (closing) { cleanup(); return; }
            tile("You",true).video.srcObject = stream;
            for (const track of stream.getTracks()) {
                const audio = track.kind === "audio";
                const label = audio ? "Mute" : "Camera off";
                button(label, btn => {
                    track.enabled = !track.enabled;
                    btn.textContent = track.enabled ? label : audio ? "Unmute" : "Camera on";
                });
            }
            const room = await send(initial);
            id = room.id;
            waiting = false;
            if (closing) { if(id) await rpc("leave"); return; }
            await poll(room);
        } catch (error) {
            if (id) rpc(waiting ? "decline" : "leave").catch(() => {});
            finish(error.message || "Call failed");
        }
    }
    window.nvRTC = {start, busy: () => active};
    if (native) start(JSON.parse(native.initial()), request);
})();
