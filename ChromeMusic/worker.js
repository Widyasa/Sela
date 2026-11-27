const hostName = "dev.widyasa.macnotch.music";
const tracks = new Map();
let port;
let activeTab;

function selectTrack() {
    const playing = [...tracks].reverse().find(([, track]) => track?.playing);
    const candidate = playing ?? [...tracks].reverse().find(([, track]) => track);
    activeTab = candidate?.[0];
    return candidate?.[1] ?? null;
}

function sendTrack() {
    const track = selectTrack();
    if (!port && !track) return;
    if (!port) {
        port = chrome.runtime.connectNative(hostName);
        port.onDisconnect.addListener(() => {
            port = undefined;
            void chrome.runtime.lastError;
        });
        port.onMessage.addListener(({ action }) => {
            if (activeTab !== undefined && ["previous", "toggle", "next"].includes(action)) {
                chrome.tabs.sendMessage(activeTab, { action }).catch(() => {});
            }
        });
    }
    port.postMessage({ track });
    if (!track) {
        port.disconnect();
        port = undefined;
    }
}

chrome.runtime.onMessage.addListener((message, sender) => {
    if (!sender.tab || !sender.url?.startsWith("https://music.youtube.com/") || message.kind !== "playback") return;
    tracks.delete(sender.tab.id);
    if (message.track) tracks.set(sender.tab.id, message.track);
    sendTrack();
});
chrome.tabs.onRemoved.addListener((id) => {
    if (tracks.delete(id)) sendTrack();
});
chrome.tabs.onUpdated.addListener((id, changes) => {
    if (changes.url && !changes.url.startsWith("https://music.youtube.com/") && tracks.delete(id)) sendTrack();
});
