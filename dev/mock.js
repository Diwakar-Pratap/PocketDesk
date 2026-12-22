(() => {
  const store = {}, prefs = { uiScale: 1, dark: true, accent: '#4C8DFF', wallpaper: 0, pointerSpeed: 1, naturalScroll: true, haptics: true, clock24: false, searchEngine: 'google', restoreSession: true };
  const now = Date.now(), item = (name, kind, size, dir) => ({ name, path: name, dir: !!dir, size, modified: now - size * 900, kind });
  const replies = {
    ready: () => prefs, 'store.get': (a) => store[a.key] ?? null, 'store.set': (a) => { store[a.key] = a.value; return null; },
    'prefs.set': (a) => { prefs[a.key] = a.value; window.desk.emit('prefs', { ...prefs }); return null; },
    'files.list': (a) => a.path ? [] : [item('Holiday', 'file', 0, true), item('budget.pdf', 'pdf', 245000), item('beach.jpg', 'image', 3200000), item('notes.txt', 'text', 812), item('song.m4a', 'audio', 5400000)],
    'files.read': () => 'Hello', 'files.write': (a) => a.path, 'ui.confirm': (a) => confirm(a.title), 'ui.prompt': (a) => prompt(a.title, a.value),
    wallpapers: () => [['#0B1F3A', '#1F5F8B', '#F0A36B'], ['#101820', '#22403A', '#7FB069'], ['#2B1B3D', '#7B3F6E', '#F2A07B'], ['#0E1116', '#1B222C', '#2C3846'], ['#DCE8F2', '#A9C6DC', '#6E9CC0'], ['#3A0F12', '#8C2F27', '#E9B872']],
    'apps.list': () => [{ id: 'custom.1', name: 'My site', url: 'https://example.org' }],
    info: () => ({ screen: '1920 × 1080', monitor: true, version: '1.0', ios: '27.1' }),
  };
  window.webkit = { messageHandlers: { desk: { postMessage: async ({ method, args }) => { console.log('desk', method, JSON.stringify(args)); return replies[method] ? replies[method](args) : null; } } } };
})();
