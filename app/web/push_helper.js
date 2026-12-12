(() => {
  'use strict';
  const supported = () => Boolean(
    window.isSecureContext && 'serviceWorker' in navigator &&
    'PushManager' in window && 'Notification' in window
  );
  const pushScope = () => new URL('./__investwatch_push__/', document.baseURI);
  const current = async () => {
    if (!supported()) return null;
    const scope = pushScope();
    const registration = await navigator.serviceWorker.getRegistration(scope.href);
    if (registration?.scope !== scope.href) return null;
    return registration.pushManager.getSubscription();
  };
  window.investwatchSupportsPush = supported;
  window.investwatchCurrentPushEndpoint = async () => (await current())?.endpoint ?? null;
  window.investwatchRevokePush = async () => {
    const subscription = await current();
    return subscription ? subscription.unsubscribe() : true;
  };
  window.investwatchEnablePush = async (publicKey) => {
    const failure = (error) => JSON.stringify({ error });
    if (!supported()) return failure('Este navegador não oferece notificações neste contexto.');
    try {
      // Request promptly during the user click, before awaiting registration.
      if (await Notification.requestPermission() !== 'granted') {
        return failure('O navegador não autorizou notificações.');
      }
      const scope = pushScope();
      const worker = new URL('./investwatch_push.js', document.baseURI);
      const registration = await navigator.serviceWorker.register(worker, { scope: scope.href });
      if (!registration.active) {
        // navigator.serviceWorker.ready may resolve a different registration.
        const waiting = registration.installing || registration.waiting;
        if (!waiting) return failure('A extensão de notificações não iniciou.');
        await new Promise((resolve, reject) => {
          let timer;
          const finish = (fn, value) => {
            clearTimeout(timer);
            waiting.removeEventListener('statechange', verify);
            fn(value);
          };
          const verify = () => {
            if (waiting.state === 'activated') finish(resolve);
            if (waiting.state === 'redundant') finish(reject, new Error('Worker failed'));
          };
          timer = setTimeout(() => finish(reject, new Error('Worker timeout')), 10000);
          waiting.addEventListener('statechange', verify);
          verify();
        });
      }

      const b64 = publicKey.replaceAll('-', '+').replaceAll('_', '/');
      const key = Uint8Array.from(atob(b64.padEnd(Math.ceil(b64.length / 4) * 4, '=')),
        (ch) => ch.charCodeAt(0));
      let subscription = await registration.pushManager.getSubscription();
      const stored = subscription?.options.applicationServerKey;
      if (stored && (stored.byteLength !== key.byteLength ||
          new Uint8Array(stored).some((val, i) => key[i] !== val))) {
        await subscription.unsubscribe();
        subscription = null;
      }
      subscription ??= await registration.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: key,
      });
      return JSON.stringify(subscription.toJSON());
    } catch (_) {
      return failure('Não foi possível registrar notificações neste navegador.');
    }
  };
})();
