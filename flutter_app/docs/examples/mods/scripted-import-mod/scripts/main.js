function onImport(input) {
  const found = btmus.library.search(input.query);
  btmus.storage.set('lastQuery', input.query);
  btmus.downloads.enqueue('https://files.example.com/song.mp3', {title: input.query});
  btmus.ui.registerScreen('scripted', 'Scripted Import');
  return {alreadyHave: found.length, queued: true};
}
