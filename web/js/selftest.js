// Developer check, run with `--selftest <dir>` (pattern source) or `--selftest <dir> --camera` (live camera).
// Exercises the pipeline, tools, still, video and time-lapse paths and writes results through the host.
export async function run(api) {
  const { S, pipe, host } = api;
  const log = [];
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const fail = async (msg) => { log.push('FAIL: ' + msg); await host.saveBlob('log.txt', new Blob([log.join('\n')], { type: 'text/plain' })); host.quit(1); };
  try {
    log.push(`host: ${host.kind}  ua: ${navigator.userAgent}`);
    log.push(`webgl float targets: ${pipe.float}  VideoEncoder: ${typeof VideoEncoder !== 'undefined'}`);
    if (host.args.camera) {
      api.startup();
      for (let i = 0; i < 240 && !(S.source === 'camera' && S.fps > 0); i++) await sleep(500);
      if (S.source !== 'camera') return fail(`no camera frames: ${S.message} cameras=${S.cameras.map((c) => c.name).join('|')}`);
      log.push(`source: ${S.cameras.find((c) => c.id === S.cameraId)?.name}`);
    } else {
      await api.openBitmap(await createImageBitmap(api.testPattern()), 'test pattern');
      log.push('source: test pattern');
    }
    await sleep(600);
    let n = 0;
    const shot = async (name) => {
      await sleep(350);
      const label = await api.saveStill(`${String(n++).padStart(2, '0')}_${name}.png`);
      log.push(`${name}: ${S.iw}x${S.ih} ${label ? 'ok' : 'NOT SAVED'}`);
    };
    S.stillFormat = 'png'; S.burn = true;
    api.doResetLook();
    await shot('plain');

    // Calibrate and measure by driving the tools the way pointer input does.
    const g = () => api.geometry();
    const v = (p) => g().imageToView(p);
    const drag = (tool, a, b) => { api.setTool(tool); api.toolDown(v(a)); api.toolMove(v(b), true); api.toolUp(); };
    api.addCalibration('test', 10, 'mm', 400);
    S.overlay.crosshair = true; S.overlay.circles = true;
    drag('line', [100, 100], [500, 100]);
    drag('circle', [900, 250], [1000, 250]);
    drag('rect', [150, 400], [450, 600]);
    api.setTool('angle'); for (const p of [[700, 600], [600, 500], [750, 450]]) { api.toolDown(v(p)); api.toolMove(v(p), false); }
    api.setTool('polygon'); for (const p of [[900, 450], [1100, 480], [1050, 650], [880, 600]]) { api.toolDown(v(p)); api.toolMove(v(p), false); }
    document.getElementById('polyFinish').click();
    api.setTool('marker'); S.markerGroup = 0; api.toolDown(v([300, 250])); api.toolDown(v([340, 270])); S.markerGroup = 1; api.toolDown(v([380, 250]));
    S.annotations.push({ id: 't', kind: 'text', points: [[560, 220]], text: 'Note here', group: 0 });
    api.setTool('pan'); api.redraw();
    const kinds = S.annotations.map((a) => a.kind).join(',');
    log.push(`annotations: ${kinds}`);
    if (kinds !== 'line,circle,rect,angle,polygon,marker,marker,marker,text') log.push('FAIL: tool interaction produced unexpected annotations');
    await shot('measure');

    for (const m of api.MODES.slice(1)) { api.applyMode(m.id); await shot('mode_' + m.id); }
    for (const [e] of api.EFFECTS.slice(1)) { api.doResetLook(); api.setSetting('effect', e); await shot('effect_' + e); }
    api.doResetLook(); S.annotations = []; api.setSetting('flipH', true); api.setSetting('rotation', 1); await shot('flipH_rot90');
    api.setSetting('flipH', false); api.setSetting('rotation', 0); api.setSetting('flipV', true); api.setSetting('straighten', 10); await shot('flipV_straighten');
    api.setSetting('flipV', false); api.setSetting('straighten', 0); api.setSetting('frameAveraging', 8); api.setSetting('noiseReduction', 0.5);
    api.setSetting('temperature', 40); api.autoWhiteBalance(); await shot('avg_nr_wb');
    api.doResetLook(); api.setSetting('frameAveraging', 1); api.captureFlat(); await shot('flatfield');
    api.clearFlat(); api.setFrozen(true); api.setSetting('effect', 'invert'); await shot('frozen');
    api.setFrozen(false); api.doResetLook();

    S.stillFormat = 'tiff'; await api.saveStill('format.tif'); S.stillFormat = 'jpeg'; await api.saveStill('format.jpg'); S.stillFormat = 'png';

    for (const codec of ['h264', 'vp9']) {
      S.codec = codec;
      await api.toggleRecording(); await sleep(2000); await api.toggleRecording();
      log.push(`video ${codec}: ${api.rec.codec} frames=${api.rec.frames} toast=${document.getElementById('toast').textContent}`);
    }
    S.codec = 'h264'; S.lapseInterval = 0.5; S.lapseVideo = true;
    await api.toggleLapse(); await sleep(3200); await api.toggleLapse();
    log.push(`timelapse video: frames=${api.rec.frames} toast=${document.getElementById('toast').textContent}`);
    S.lapseVideo = false;
    await api.toggleLapse(); await sleep(1700); await api.toggleLapse();
    log.push(`timelapse sequence: frames=${S.lapseFrames}`);

    api.zoomBy(4); S.peaking = true; S.tab = 'measure'; api.renderAll(); api.redraw();
    await sleep(800);
    log.push(`fps ${S.fps.toFixed(1)} focus ${S.focus.toFixed(2)} zoom ${S.zoom}`);
    await host.capturePage('ui.png');
    await host.saveBlob('log.txt', new Blob([log.join('\n')], { type: 'text/plain' }));
    localStorage.removeItem('mscope-state');
    host.quit(log.some((l) => l.startsWith('FAIL')) ? 1 : 0);
  } catch (e) {
    await fail(String(e && e.stack || e));
  }
}
