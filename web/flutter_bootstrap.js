{{flutter_js}}
{{flutter_build_config}}

const rosterBuild = '__ROSTER_BUILD__';
const isRosterRelease = /^[a-f0-9]{40}$/.test(rosterBuild);
const launchParams = new URL(window.location.href).searchParams;
const retry = launchParams.get('retry');

if (isRosterRelease) {
  for (const build of _flutter.buildConfig.builds) {
    if (build.mainJsPath === 'main.dart.js') {
      const assetParams = new URLSearchParams({ 'rb-build': rosterBuild });
      if (retry) assetParams.set('rb-retry', retry);
      build.mainJsPath = 'main.dart.js?' + assetParams;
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
  const showStage = (stage) => window.dispatchEvent(
    new CustomEvent('roster-startup-stage', { detail: stage }),
  );
  const showError = (error) => {
    console.error('Roster Buddy could not start', error);
    window.dispatchEvent(new Event('roster-startup-error'));
  };
  const config = {};
  if (launchParams.get('renderer') === 'cdn') {
    config.canvasKitBaseUrl = 'https://www.gstatic.com/flutter-canvaskit/' +
      _flutter.buildConfig.engineRevision + '/';
  }
  try {
    showStage('Downloading the app');
    await _flutter.loader.load({
      config,
      onEntrypointLoaded: async (initializer) => {
        try {
          showStage('Starting the display');
          const runner = await initializer.initializeEngine(config);
          showStage('Opening Roster Buddy');
          await runner.runApp();
        } catch (error) {
          showError(error);
        }
      },
    });
  } catch (error) {
    showError(error);
  }
}
void startRosterBuddy();
