(() => {
    let bar;
    let player;
    let timer;
    let previous;
    const states = ["play", "pause", "ended", "seeked", "loadedmetadata", "durationchange"];
    const pageObserver = new MutationObserver(bind);
    const playerObserver = new MutationObserver(schedule);

    function send(force = false) {
        const title = bar?.querySelector(".title")?.textContent.trim();
        const artist = bar?.querySelector(".byline a")?.textContent.trim() ??
            bar?.querySelector(".byline")?.textContent.trim() ?? "";
        const album = bar?.querySelectorAll(".byline a")?.[1]?.textContent.trim() ?? "";
        const imageURL = bar?.querySelector("img")?.currentSrc || null;
        const duration = Number.isFinite(player?.duration) ? player.duration : 0;
        const track = title && player && !player.ended ? {
            title, artist, album, imageURL, duration,
            position: Number.isFinite(player.currentTime) ? player.currentTime : 0,
            playing: !player.paused,
        } : null;
        const key = JSON.stringify(track && { ...track, position: 0 });
        if (force || key !== previous) {
            previous = key;
            chrome.runtime.sendMessage({ kind: "playback", track }).catch(() => {});
        }
    }

    function schedule() {
        if (timer) return;
        timer = setTimeout(() => { timer = undefined; send(); }, 120);
    }

    function resync() { send(true); }

    function bind() {
        const currentBar = document.querySelector("ytmusic-player-bar");
        const currentPlayer = document.querySelector("video.html5-main-video, audio");
        let changed = false;
        if (currentBar !== bar) {
            playerObserver.disconnect();
            bar = currentBar;
            if (bar) playerObserver.observe(bar, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ["src"] });
            changed = true;
        }
        if (currentPlayer !== player) {
            for (const state of states) player?.removeEventListener(state, resync);
            player = currentPlayer;
            for (const state of states) player?.addEventListener(state, resync);
            changed = true;
        }
        if (changed) schedule();
        if (bar && player) pageObserver.disconnect();
    }

    chrome.runtime.onMessage.addListener(({ action }) => {
        if (action === "toggle") {
            if (player?.paused) player.play().catch(() => {});
            else player?.pause();
        } else if (action === "previous") {
            bar?.querySelector(".previous-button")?.click();
        } else if (action === "next") {
            bar?.querySelector(".next-button")?.click();
        }
    });
    document.addEventListener("yt-navigate-finish", () => {
        bind();
        if (!bar || !player) pageObserver.observe(document.body, { childList: true, subtree: true });
    });
    bind();
    if (!bar || !player) pageObserver.observe(document.body, { childList: true, subtree: true });
    send(true);
})();
