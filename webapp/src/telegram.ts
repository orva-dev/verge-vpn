export interface TelegramWebApp {
  initData: string;
  initDataUnsafe?: {
    user?: {
      id: number;
      first_name?: string;
      username?: string;
    };
  };
  platform?: string;
  colorScheme?: 'light' | 'dark';
  ready: () => void;
  expand: () => void;
  close: () => void;
  setHeaderColor?: (color: string) => void;
  setBackgroundColor?: (color: string) => void;
  openLink: (url: string) => void;
  openTelegramLink: (url: string) => void;
  HapticFeedback?: {
    impactOccurred: (style: 'light' | 'medium' | 'heavy' | 'rigid' | 'soft') => void;
    notificationOccurred: (type: 'error' | 'success' | 'warning') => void;
    selectionChanged: () => void;
  };
  BackButton?: {
    show: () => void;
    hide: () => void;
    onClick: (cb: () => void) => void;
    offClick: (cb: () => void) => void;
  };
  MainButton?: {
    text: string;
    color?: string;
    textColor?: string;
    show: () => void;
    hide: () => void;
    onClick: (cb: () => void) => void;
    offClick: (cb: () => void) => void;
  };
}

declare global {
  interface Window {
    Telegram?: {
      WebApp?: TelegramWebApp;
    };
  }
}

export function getTelegram(): TelegramWebApp | null {
  return window.Telegram?.WebApp ?? null;
}

export function haptic(kind: 'light' | 'medium' | 'success' | 'error' | 'select' = 'light'): void {
  const hf = getTelegram()?.HapticFeedback;
  if (!hf) return;
  if (kind === 'select') {
    hf.selectionChanged();
  } else if (kind === 'success' || kind === 'error') {
    hf.notificationOccurred(kind);
  } else {
    hf.impactOccurred(kind);
  }
}

export type OsKind = 'macos' | 'ios' | 'android' | 'windows';

export function detectOs(): OsKind {
  const tgPlatform = (getTelegram()?.platform || '').toLowerCase();
  const ua = navigator.userAgent.toLowerCase();
  if (tgPlatform.includes('macos') || (!tgPlatform && ua.includes('macintosh'))) return 'macos';
  if (tgPlatform === 'ios' || ua.includes('iphone') || ua.includes('ipad')) return 'ios';
  if (tgPlatform === 'android' || ua.includes('android')) return 'android';
  return 'windows';
}
