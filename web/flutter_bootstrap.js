{{flutter_js}}
{{flutter_build_config}}

const rosterBuild = '__ROSTER_BUILD__';
const isRosterRelease = /^[a-f0-9]{40}$/.test(rosterBuild);

if (isRosterRelease) {
  for (const build of _flutter.buildConfig.builds) {
    if (build.mainJsPath === 'main.dart.js') {
      build.mainJsPath = 'main.dart.js?rb-build=' + rosterBuild;
    }
  }
}

async function retireLegacyWorker() {
  try {
    if (!('serviceWorker' in navigator)) return;
    const scope = new URL('.', document.baseURI).href;
    const registrations = await navigator.serviceWorker.getRegistrations();
    await Promise.all(registrations
      .filter(registration => registration.scope === scope &&
        [registration.active, registration.waiting, registration.installing]
          .some(worker => worker && new URL(worker.scriptURL).pathname.endsWith('/flutter_service_worker.js')))
      .map(registration => registration.unregister()));
  } catch (error) {
    console.warn('Could not retire the old app worker', error);
  }
}

// App startup is independent of the browser's service-worker APIs.
void retireLegacyWorker();

async function startRosterBuddy() {
  try {
    await _flutter.loader.load();
  } catch (error) {
    console.error('Roster Buddy could not start', error);
    window.dispatchEvent(new Event('roster-startup-error'));
  }
}
void startRosterBuddy();
