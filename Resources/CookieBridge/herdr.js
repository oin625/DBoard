// One dedicated background tab. Only the local panel can send these actions.
(() => {
  let port, tabId, session, timer, attached = false, capturing = false;
  let size = "", serial = Promise.resolve();
  const tabs = new Map();
  let owner, lastFrame, lastOrigin;
  let viewport, movingUntil = 0, activeUntil = 0, captureAgain = false;
  const send = (method, params = {}) => chrome.debugger.sendCommand({tabId}, method, params);
  const report = error => port?.postMessage({session, error});
  const web = url => /^https?:\/\//i.test(url || "");

  async function pause() {
    clearTimeout(timer);
    movingUntil = activeUntil = 0;
    captureAgain = false;
    timer = undefined;
    lastFrame = lastOrigin = undefined;
    size = "";
    if (attached) {
      attached = false;
      await chrome.debugger.detach({tabId}).catch(() => {});
    }
  }

  function requestFrame(delay = 0) {
    clearTimeout(timer);
    if (!attached) return;
    if (capturing) {
      captureAgain = true;
      return;
    }
    timer = setTimeout(capture, delay);
  }

  async function capture() {
    if (!attached) return;
    capturing = true;
    const started = Date.now();
    const current = session;
    try {
      const tab = await chrome.tabs.get(tabId);
      if (tab.active) {
        await pause();
        release();
        return;
      }
      if (!web(tab.url)) return report("正在等待 Chrome 加载网页");
      if (current !== session || tab.id !== tabId || !attached) return;
      const moving = Date.now() < movingUntil;
      const options = moving
        ? {format:"jpeg", quality:88, clip:{...viewport, x:0, y:0, scale:0.7}}
        : {format:"png", optimizeForSpeed:true};
      const {data} = await send("Page.captureScreenshot", {...options, fromSurface:true});
      if (attached && session === current && tab.id === tabId) {
        const origin = new URL(tab.url).origin;
        if (data === lastFrame && origin === lastOrigin) return;
        if (data.length > 11000000) return report("网页画面过大，请缩小面板");
        port?.postMessage({session, [moving ? "jpeg" : "png"]:data, origin});
        lastFrame = data;
        lastOrigin = origin;
      }
    } catch {
      if (attached && current === session && !lastFrame) report("页面加载中，若持续失败请点刷新");
    } finally {
      capturing = false;
      const now = Date.now();
      const interval = now < movingUntil ? 33 : now < activeUntil ? 65 : 320;
      const delay = captureAgain ? 0 : Math.max(0, interval - (now - started));
      captureAgain = false;
      if (attached) requestFrame(delay);
    }
  }

  async function show(action) {
    if (!action.owner || (action.url && !web(action.url))) throw Error();
    if (owner !== action.owner) {
      await pause();
      owner = action.owner;
      tabId = tabs.get(owner);
    }
    lastFrame = lastOrigin = undefined;
    session = action.session;
    if (!tabId) {
      if (!action.url) return report("点击会话链接或输入网址");
      const window = await chrome.windows.getLastFocused({windowTypes:["normal"]});
      const tab = await chrome.tabs.create({windowId:window.id, active:false, url:action.url});
      tabId = tab.id;
      tabs.set(owner, tabId);
    } else {
      const existing = await chrome.tabs.get(tabId);
      if (existing.active || existing.id !== tabId) {
        await pause();
        return release();
      }
      if (action.url) await chrome.tabs.update(tabId, {url:action.url});
    }
    const target = await chrome.tabs.get(tabId);
    if (target.active || target.id !== tabId) return release();
    if (!attached) {
      await chrome.debugger.attach({tabId}, "1.3");
      attached = true;
    }
    const width = Math.min(3200, Math.max(100, Math.round(action.width)));
    const height = Math.min(2400, Math.max(100, Math.round(action.height)));
    if (size !== width + "/" + height) {
      const deviceScaleFactor = Math.min(2, Math.sqrt(6000000 / (width * height)));
      await send("Emulation.setDeviceMetricsOverride", {width, height, deviceScaleFactor, mobile:false});
      size = width + "/" + height;
    }
    viewport = {width, height};
    movingUntil = 0;
    activeUntil = Date.now() + 800;
    requestFrame();
  }

  async function handle(action) {
    if (action.op === "pause") return pause();
    if (action.op === "show") return show(action);
    if (!attached || action.session !== session || action.owner !== owner) return;
    if (action.op === "ping") return;
    await dispatch(action);
    if (!attached || action.session !== session) return;
    const now = Date.now();
    activeUntil = now + 500;
    if (action.op === "wheel") movingUntil = now + 140;
    requestFrame();
  }

  async function dispatch(action) {
    const {x, y} = action;
    switch (action.op) {
      case "back": return chrome.tabs.goBack(tabId);
      case "forward": return chrome.tabs.goForward(tabId);
      case "reload": return chrome.tabs.reload(tabId);
      case "tap":
        for (const type of ["mouseMoved", "mousePressed", "mouseReleased"]) {
          await send("Input.dispatchMouseEvent", {type, x, y, button:"left", clickCount:1});
        }
        break;
      case "wheel":
        return send("Input.dispatchMouseEvent", {type:"mouseWheel", x, y,
          deltaX:action.dx, deltaY:action.dy});
      case "text":
        return send("Input.insertText", {text:action.text});
      case "key":
        for (const type of ["keyDown", "keyUp"]) {
          await send("Input.dispatchKeyEvent", {type, key:action.key,
            windowsVirtualKeyCode:action.code, modifiers:action.shift ? 8 : 0,
            text:type === "keyDown" && action.code === 13 ? "\r" : ""});
        }
        break;
    }
  }

  function release() {
    tabs.delete(owner);
    lastFrame = lastOrigin = undefined;
    clearTimeout(timer);
    timer = tabId = undefined;
    attached = false;
    size = "";
    report("网页已断开，请重新打开链接");
  }
  function forget(id) {
    for (const [key, value] of tabs) {
      if (value === id) tabs.delete(key);
    }
  }
  chrome.tabs.onRemoved.addListener(id => {
    forget(id);
    if (id === tabId) release();
  });
  chrome.tabs.onActivated.addListener(info => {
    forget(info.tabId);
    if (info.tabId !== tabId) return;
    const id = tabId;
    if (attached) chrome.debugger.detach({tabId:id}).catch(() => {});
    release();
  });
  chrome.debugger.onDetach.addListener(source => {
    if (attached && source.tabId === tabId) release();
  });

  function connect() {
    if (port) return;
    const connection = chrome.runtime.connectNative("com.dboard.herdr");
    port = connection;
    connection.onMessage.addListener(action => {
      serial = serial.then(() => {
        if (port === connection) return handle(action);
      }).catch(() => report("操作失败，请检查 Chrome 的调试权限或重新打开链接"));
    });
    connection.onDisconnect.addListener(() => {
      void chrome.runtime.lastError;
      port = undefined;
      serial = serial.then(pause);
    });
  }
  chrome.runtime.onMessage.addListener((message, sender, reply) => {
    if (sender.url !== chrome.runtime.getURL("popup.html")) return;
    if (message.cmd === "herdr-toggle") {
      const enabled = !port;
      chrome.storage.local.set({herdrEnabled:enabled});
      if (enabled) connect();
      else {
        port.disconnect();
        port = undefined;
        serial = serial.then(pause);
      }
    }
    if (message.cmd === "herdr-status" || message.cmd === "herdr-toggle") reply({connected:!!port});
  });
  chrome.storage.local.get("herdrEnabled").then(state => { if (state.herdrEnabled) connect(); });
})();
