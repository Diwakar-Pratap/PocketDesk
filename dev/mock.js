(() => {
  const store = {}, prefs = { uiScale: 1, dark: true, accent: '#4C8DFF', wallpaper: 0, pointerSpeed: 1, naturalScroll: true, haptics: true, clock24: false, searchEngine: 'google', restoreSession: true, checkUpdates: true };
  let news = { state: 'idle', version: '1.0.1' };
  const tell = (n) => { news = { ...news, ...n }; window.desk.emit('updates', news); };
  const now = Date.now(), item = (name, kind, size, dir) => ({ name, path: name, dir: !!dir, size, modified: now - size * 900, kind });
  const replies = {
    ready: () => prefs, 'store.get': (a) => store[a.key] ?? null, 'store.set': (a) => { store[a.key] = a.value; return null; },
    'prefs.set': (a) => { prefs[a.key] = a.value; window.desk.emit('prefs', { ...prefs }); return null; },
    'files.list': (a) => a.path ? [] : [item('Holiday', 'file', 0, true), item('budget.pdf', 'pdf', 245000), item('beach.jpg', 'image', 3200000), item('notes.txt', 'text', 812), item('song.m4a', 'audio', 5400000)],
    'files.read': () => 'Hello', 'files.write': (a) => a.path, 'ui.confirm': (a) => confirm(a.title), 'ui.prompt': (a) => prompt(a.title, a.value),
    wallpapers: () => [['#0B1F3A', '#1F5F8B', '#F0A36B'], ['#101820', '#22403A', '#7FB069'], ['#2B1B3D', '#7B3F6E', '#F2A07B'], ['#0E1116', '#1B222C', '#2C3846'], ['#DCE8F2', '#A9C6DC', '#6E9CC0'], ['#3A0F12', '#8C2F27', '#E9B872']],
    'apps.list': () => [{ id: 'custom.1', name: 'My site', url: 'https://example.org' }],
    'photos.albums': () => [{ id: 'a', name: 'Favourites', count: 12 }, { id: 'b', name: 'Holiday in the mountains 2026', count: 48 }],
    'photos.list': (a) => ({ total: 60, items: a.from ? [] : Array.from({ length: 60 }, (_, i) => ({ id: 'p/' + i, video: i % 7 === 3, seconds: 63, at: now - i * 1.6 * 864e5 })) }),
    'contacts.list': () => ['Anna Haro', 'Daniel Higgins', 'David Taylor', 'Hank Zakroff', 'John Appleseed', 'Kate Bell'].map((name, i) => ({ id: name, name, company: i % 2 ? 'Creative Consulting' : '', phones: [{ label: 'mobile', value: '(555) 564-858' + i }, { label: 'home', value: '555-478-767' + i }], emails: [{ label: 'work', value: 'someone' + i + '@example.com' }] })),
    'calendar.list': () => ['Dentist', 'Team lunch', 'Call with the bank about the new account', 'Gym', 'Dinner'].map((title, i) => { const d = new Date(); d.setHours(9 + i * 2, 0, 0, 0); d.setDate(d.getDate() + (i > 3 ? 2 : 0)); return { title, from: +d, to: +d + 36e5, allDay: false, place: i ? '' : 'High Street 4', calendar: 'Home', color: ['rgb(80,140,250)', 'rgb(230,90,80)', 'rgb(70,180,110)'][i % 3] }; }),
    'calendar.add': () => 'Home',
    updates: () => news,
    'updates.check': () => { tell({ state: 'checking' }); setTimeout(() => tell({ state: 'available', next: '1.0.2', news: '• The first thing that is new, told in a sentence.\n• The second one.' }), 900); return null; },
    info: () => ({ screen: '1920 × 1080', monitor: true, version: '1.0', ios: '27.1' }),
  };
  window.webkit = { messageHandlers: { desk: { postMessage: async ({ method, args }) => { console.log('desk', method, JSON.stringify(args)); return replies[method] ? replies[method](args) : null; } } } };
})();
