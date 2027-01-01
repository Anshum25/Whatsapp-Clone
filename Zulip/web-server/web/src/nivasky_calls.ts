import * as channel from "./channel.ts";
import "./nivasky_rtc.js";

type Payload = Record<string, unknown>;
type Incoming = {id: string; name: string; title: string; video: boolean; remaining: number};
type Reply = Payload & {incoming?: Incoming};
type RTCPanel = {
    busy: () => boolean;
    start: (request: Payload, send: (payload: Payload) => Promise<Reply>) => Promise<void>;
};
const rtc = (window as Window & {nvRTC?: RTCPanel}).nvRTC;
const device = [...crypto.getRandomValues(new Uint8Array(16))].join("-");
let prompt: HTMLDialogElement | undefined;
let incomingId: string | undefined;
let sound: AudioContext | undefined;
let ringing: number | undefined;

function send(payload: Payload): Promise<Reply> {
    return new Promise((resolve, reject) => {
        channel.post({
            url: "/json/nivasky/calls",
            data: {payload: JSON.stringify({...payload, device})},
            success(data) { resolve(data as Reply); },
            error(xhr) { reject(new Error(channel.xhr_error_message("Call unavailable", xhr))); },
        });
    });
}

function dismiss(): void {
    prompt?.remove();
    prompt = undefined;
    incomingId = undefined;
    clearInterval(ringing);
}

function tone(): void {
    if (!sound || sound.state !== "running") return;
    for (const delay of [0, 0.3]) {
        const start = sound.currentTime + delay;
        const oscillator = sound.createOscillator();
        const volume = sound.createGain();
        oscillator.frequency.value = 640;
        volume.gain.setValueAtTime(0, start);
        volume.gain.linearRampToValueAtTime(0.08, start + 0.03);
        volume.gain.linearRampToValueAtTime(0, start + 0.24);
        oscillator.connect(volume).connect(sound.destination);
        oscillator.start(start);
        oscillator.stop(start + 0.25);
    }
}

async function poll(): Promise<void> {
    try {
        if (!rtc || rtc.busy()) return;
        const {incoming} = await send({op: "sync"});
        if (!incoming || rtc.busy()) { dismiss(); return; }
        if (incomingId === incoming.id) return;
        dismiss();
        incomingId = incoming.id;
        prompt = document.createElement("dialog");
        prompt.className = "nv-ringing";
        const title = document.createElement("strong");
        title.textContent = incoming.name;
        const detail = document.createElement("p");
        detail.textContent = "Incoming " + (incoming.video ? "video" : "voice") + " call " + incoming.title;
        prompt.append(title, detail);
        const decline = (): void => {
            dismiss();
            void send({op: "decline", id: incoming.id}).catch(() => {});
        };
        prompt.oncancel = decline;
        for (const label of ["Decline", "Answer"]) {
            const button = document.createElement("button");
            button.textContent = label;
            button.onclick = () => {
                if (label === "Decline") { decline(); return; }
                dismiss();
                void rtc.start({...incoming, op: "answer"}, send);
            };
            prompt.append(button);
        }
        document.body.append(prompt);
        prompt.showModal();
        tone();
        ringing = window.setInterval(tone, 2000);
    } catch {
        dismiss();
    } finally {
        window.setTimeout(() => void poll(), 2600);
    }
}

export function initialize(): void {
    if (!window.isSecureContext || !navigator.mediaDevices || !rtc) return;
    document.addEventListener("pointerdown", () => {
        sound = new AudioContext();
        void sound.resume();
    }, {once: true});
    void poll();
}

export function call(video: boolean, group?: number, dm?: string): void {
    if (!rtc || !navigator.mediaDevices || !window.isSecureContext) {
        window.alert("Microphone and camera access requires HTTPS. Use the NIVASKY Android app on this network.");
        return;
    }
    if (rtc.busy() || (!group && !dm)) return;
    if (!window.confirm("Ring this chat for a " + (video ? "video" : "voice") + " call?")) return;
    const target = group ? {channel: group} : {users: JSON.parse(dm!) as number[]};
    void rtc.start({op: "start", video, ...target}, send);
}
