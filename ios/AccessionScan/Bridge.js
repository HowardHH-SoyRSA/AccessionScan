// Injected at document start into the app's bundled page, main frame only.
(() => {
  'use strict';
  const send = (action, args = []) => window.webkit.messageHandlers.scanner.postMessage({action, args});
  const bridge = {
    startSmooth: () => send('startSmooth'),
    startLive: () => send('startLive'),
    stopLive: () => send('stopLive'),
    nextFrame: () => send('nextFrame'),
    setLiveCrop: (x,y,w,h) => send('setLiveCrop', [x,y,w,h]),
    pick: source => send('pick', [source]),
    exportCsv: (name,csv) => send('exportCsv', [name,csv])
  };
  Object.defineProperty(window, 'AccessionNative', {value: Object.freeze(bridge)});
  // Use light status icons over the camera, and the system style elsewhere.
  let scanning = false;
  document.addEventListener('DOMContentLoaded', () => {
    const root = document.documentElement;
    const update = () => {
      const active = root.classList.contains('scanning');
      if (active !== scanning) { scanning = active; send('appearance', [active]); }
    };
    new MutationObserver(update).observe(root, {attributes:true, attributeFilter:['class']});
    update();
  }, {once:true});
})();
