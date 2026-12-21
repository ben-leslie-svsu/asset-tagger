let audio: AudioContext | null = null;

/** ATS's two-tone siren: 880 and 660 Hz, changing every 0.15 s, for 1.2 s. */
export function siren(volume: number) {
  if (volume <= 0) return;
  try {
    audio ??= new AudioContext();
    void audio.resume();
    const tone = audio.createOscillator(); const gain = audio.createGain();
    const start = audio.currentTime + 0.02;
    for (let i = 0; i < 8; i++) tone.frequency.setValueAtTime(i % 2 ? 660 : 880, start + i * 0.15);
    gain.gain.value = (volume / 100) * 0.9;
    tone.connect(gain).connect(audio.destination);
    tone.start(start); tone.stop(start + 1.2);
  } catch { /* no sound on this PC: the banner still flashes */ }
}
