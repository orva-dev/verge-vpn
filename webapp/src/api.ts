import { getTelegram } from './telegram';

export interface SubscriptionInfo {
  active: boolean;
  status: string;
  plan: string | null;
  plan_label: string;
  expires_at: string | null;
  expires_label: string | null;
  device_limit: number;
  devices_used: number;
  location: string;
  node_id: string | null;
  node_location_ru: string | null;
  verge_uri: string | null;
  vless_sub_url: string | null;
  vless_uri: string | null;
}

export interface MeResponse {
  user: {
    telegram_id: number;
    username: string | null;
    first_name: string;
    trial_used: boolean;
    preferred_location: string;
    is_banned: boolean;
  };
  subscription: SubscriptionInfo;
  referral: {
    invited_count: number;
    rewarded_count: number;
    bonus_days_earned: number;
    link: string;
    bonus_days_per_friend: number;
  };
  orders: Array<{
    order_id: string;
    tariff_code: string;
    amount_rub: number;
    provider: string;
    status: string;
    is_gift: boolean;
    created_at: string | null;
  }>;
  links: {
    support_url: string;
    macos_dmg_url: string;
    happ_appstore_url: string;
    v2raytun_android_url: string;
    hiddify_windows_url: string;
    ios_early_access_url: string;
  };
}

export interface TariffItem {
  code: string;
  plan: string;
  title: string;
  duration_label: string;
  duration_days: number;
  price_rub: number;
  device_limit: number;
  discount_pct: number;
  is_best: boolean;
  subtitle: string;
}

export interface TariffsResponse {
  tariffs: TariffItem[];
  locations: Array<{ code: string; label: string; short: string }>;
  providers: Array<{ id: string; label: string }>;
}

async function apiRequest<T>(path: string, init?: RequestInit): Promise<T> {
  const tg = getTelegram();
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    ...((init?.headers as Record<string, string>) || {}),
  };
  if (tg?.initData) {
    headers['X-Telegram-Init-Data'] = tg.initData;
  }
  const resp = await fetch(path, { ...init, headers });
  const data = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(data.detail || `Ошибка ${resp.status}`);
  }
  return data as T;
}

export const api = {
  getMe: () => apiRequest<MeResponse>('/api/me'),
  getTariffs: () => apiRequest<TariffsResponse>('/api/tariffs'),
  setLocation: (location: string) =>
    apiRequest<{ ok: boolean; location: string }>('/api/location', {
      method: 'POST',
      body: JSON.stringify({ location }),
    }),
  activateTrial: (location: string) =>
    apiRequest<{ ok: boolean; message: string; subscription: SubscriptionInfo }>('/api/trial', {
      method: 'POST',
      body: JSON.stringify({ location }),
    }),
  rotateKeys: () =>
    apiRequest<{ ok: boolean; message: string; subscription: SubscriptionInfo }>('/api/rotate', {
      method: 'POST',
    }),
  applyPromo: (code: string) =>
    apiRequest<{ ok: boolean; message: string; subscription: SubscriptionInfo }>('/api/promo', {
      method: 'POST',
      body: JSON.stringify({ code }),
    }),
  createOrder: (payload: {
    tariff_code: string;
    provider: string;
    location: string;
    promo_code?: string;
    is_gift?: boolean;
  }) =>
    apiRequest<{
      ok: boolean;
      order_id: string;
      provider: string;
      amount_rub: number;
      currency_amount: string;
      pay_url: string | null;
      stars_amount: number | null;
    }>('/api/orders', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
};
