class AudioController {
  private bgmEl: HTMLAudioElement | null = null;
  private voiceEl: HTMLAudioElement | null = null;
  private currentTrack: string | null = null;
  private muted = false;
  private unlocked = false;

  unlock() {
    this.unlocked = true;
    if (this.currentTrack && !this.muted) {
      this.playBgm(this.currentTrack);
    }
  }

  isMuted(): boolean {
    return this.muted;
  }

  toggleMute(): boolean {
    this.muted = !this.muted;
    if (this.bgmEl) {
      this.bgmEl.muted = this.muted;
      if (!this.muted && this.unlocked) this.bgmEl.play().catch(() => {});
    }
    if (this.voiceEl) {
      this.voiceEl.muted = this.muted;
    }
    return this.muted;
  }

  playBgm(track: string | null) {
    if (!track) return;
    if (this.currentTrack === track && this.bgmEl && !this.bgmEl.paused) return;
    this.currentTrack = track;
    if (!this.unlocked) return;

    if (!this.bgmEl) {
      this.bgmEl = new Audio();
      this.bgmEl.loop = true;
      this.bgmEl.volume = 0.55;
    }
    const src = `./media/bgm/${encodeURIComponent(track)}.m4a`;
    if (!this.bgmEl.src.endsWith(src.slice(1))) {
      this.bgmEl.src = src;
    }
    this.bgmEl.muted = this.muted;
    if (!this.muted) {
      this.bgmEl.play().catch(() => {});
    }
  }

  playVoice(voiceId: string | null) {
    if (!voiceId || !this.unlocked || this.muted) return;
    if (!this.voiceEl) {
      this.voiceEl = new Audio();
      this.voiceEl.volume = 0.95;
    }
    this.voiceEl.pause();
    this.voiceEl.src = `./media/voice/${encodeURIComponent(voiceId)}.m4a`;
    this.voiceEl.currentTime = 0;
    this.voiceEl.muted = this.muted;
    this.voiceEl.play().catch(() => {});
  }
}

export const audio = new AudioController();
