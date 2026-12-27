import { useCallback, useEffect, useMemo, useState } from 'react';
import { api, MeResponse, TariffItem, TariffsResponse } from './api';
import { CopyIcon, GiftIcon, HelpIcon, HomeIcon, LayersIcon, ShieldIcon } from './icons';
import { detectOs, getTelegram, haptic, OsKind } from './telegram';

type Tab = 'home' | 'tariffs' | 'gifts' | 'help';

function formatRub(val: number): string {
  return `${val.toLocaleString('ru-RU')} ₽`;
}

const OS_LABEL: Record<OsKind, string> = {
  macos: 'macOS',
  ios: 'iPhone / iPad',
  android: 'Android',
  windows: 'Windows',
};

export default function App() {
  const [tab, setTab] = useState<Tab>('home');
  const [me, setMe] = useState<MeResponse | null>(null);
  const [catalog, setCatalog] = useState<TariffsResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [planGroup, setPlanGroup] = useState<'standard' | 'pro_personal'>('standard');
  const [selectedTariff, setSelectedTariff] = useState<string>('std_6m');
  const [selectedProvider, setSelectedProvider] = useState<string>('stars');
  const [promoInput, setPromoInput] = useState('');
  const [toast, setToast] = useState<{ text: string; isError?: boolean } | null>(null);
  const [os] = useState<OsKind>(() => detectOs());

  const showToast = useCallback((text: string, isError = false) => {
    setToast({ text, isError });
    window.setTimeout(() => setToast(null), 3200);
  }, []);

  const loadData = useCallback(async () => {
    try {
      const [meData, tariffsData] = await Promise.all([api.getMe(), api.getTariffs()]);
      setMe(meData);
      setCatalog(tariffsData);
      if (tariffsData.providers.length > 0) {
        setSelectedProvider((prev) =>
          tariffsData.providers.some((p) => p.id === prev) ? prev : tariffsData.providers[0].id
        );
      }
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Не удалось загрузить данные', true);
    } finally {
      setLoading(false);
    }
  }, [showToast]);

  useEffect(() => {
    const tg = getTelegram();
    if (tg) {
      tg.ready();
      tg.expand();
      tg.setHeaderColor?.('#050807');
      tg.setBackgroundColor?.('#050807');
    }
    loadData();
  }, [loadData]);

  useEffect(() => {
    const tg = getTelegram();
    if (!tg?.BackButton) return;
    const handleBack = () => {
      haptic('select');
      setTab('home');
    };
    if (tab !== 'home') {
      tg.BackButton.show();
      tg.BackButton.onClick(handleBack);
    } else {
      tg.BackButton.hide();
    }
    return () => {
      tg.BackButton?.offClick(handleBack);
    };
  }, [tab]);

  const visibleTariffs = useMemo<TariffItem[]>(() => {
    if (!catalog) return [];
    return catalog.tariffs.filter((t) => t.plan === planGroup);
  }, [catalog, planGroup]);

  const openExternal = (url: string) => {
    haptic('light');
    const tg = getTelegram();
    if (url.startsWith('https://t.me/') && tg?.openTelegramLink) {
      tg.openTelegramLink(url);
      return;
    }
    if (tg?.openLink) {
      tg.openLink(url);
    } else {
      window.open(url, '_blank', 'noopener,noreferrer');
    }
  };

  const copyText = async (text: string, label: string) => {
    haptic('light');
    try {
      await navigator.clipboard.writeText(text);
      showToast(`${label} скопировано`);
    } catch {
      showToast('Не удалось скопировать', true);
    }
  };

  const handleSelectLocation = async (code: string) => {
    haptic('select');
    try {
      await api.setLocation(code);
      setMe((prev) =>
        prev
          ? {
              ...prev,
              user: { ...prev.user, preferred_location: code },
              subscription: { ...prev.subscription, location: code },
            }
          : prev
      );
      showToast('Локация сохранена');
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Ошибка', true);
    }
  };

  const handleTrial = async () => {
    haptic('medium');
    setBusy(true);
    try {
      const res = await api.activateTrial(me?.user.preferred_location || 'auto');
      setMe((prev) =>
        prev
          ? {
              ...prev,
              user: { ...prev.user, trial_used: true },
              subscription: res.subscription,
            }
          : prev
      );
      haptic('success');
      showToast(res.message);
      setTab('home');
    } catch (err) {
      haptic('error');
      showToast(err instanceof Error ? err.message : 'Ошибка активации триала', true);
    } finally {
      setBusy(false);
    }
  };

  const handleConnect = () => {
    if (!me) return;
    if (!me.subscription.active) {
      haptic('select');
      setTab('tariffs');
      return;
    }
    if (me.subscription.status === 'provisioning') {
      showToast('Личный сервер ещё разворачивается (60-90 сек)');
      return;
    }
    const subUrl = me.subscription.vless_sub_url || '';
    const vergeUri = me.subscription.verge_uri || '';
    if (os === 'macos' && vergeUri) {
      openExternal(vergeUri);
    } else if (os === 'ios' && subUrl) {
      openExternal(`happ://add/${subUrl}`);
    } else if (os === 'android' && subUrl) {
      openExternal(`v2raytun://import/${subUrl}`);
    } else if (os === 'windows' && subUrl) {
      openExternal(`hiddify://import/${subUrl}`);
    } else {
      setTab('help');
    }
  };

  const handleCreateOrder = async (isGift: boolean) => {
    if (!me || !selectedTariff) return;
    haptic('medium');
    setBusy(true);
    try {
      const res = await api.createOrder({
        tariff_code: selectedTariff,
        provider: selectedProvider,
        location: me.user.preferred_location || 'auto',
        promo_code: promoInput.trim() || undefined,
        is_gift: isGift,
      });
      if (res.pay_url) {
        openExternal(res.pay_url);
        showToast(`Счёт ${res.order_id} создан`);
      } else if (res.provider === 'stars') {
        haptic('success');
        showToast(`Заказ ${res.order_id} (${res.currency_amount}) создан. Заверши оплату Stars в чате с ботом.`);
      } else {
        showToast(`Заказ ${res.order_id} создан`);
      }
      await loadData();
    } catch (err) {
      haptic('error');
      showToast(err instanceof Error ? err.message : 'Не удалось создать счёт', true);
    } finally {
      setBusy(false);
    }
  };

  const handleRotate = async () => {
    haptic('medium');
    setBusy(true);
    try {
      const res = await api.rotateKeys();
      setMe((prev) => (prev ? { ...prev, subscription: res.subscription } : prev));
      haptic('success');
      showToast(res.message);
    } catch (err) {
      haptic('error');
      showToast(err instanceof Error ? err.message : 'Ошибка перевыпуска', true);
    } finally {
      setBusy(false);
    }
  };

  const handlePromo = async () => {
    if (!promoInput.trim()) return;
    haptic('medium');
    setBusy(true);
    try {
      const res = await api.applyPromo(promoInput.trim());
      haptic('success');
      showToast(res.message);
      setPromoInput('');
      await loadData();
    } catch (err) {
      haptic('error');
      showToast(err instanceof Error ? err.message : 'Промокод не подошёл', true);
    } finally {
      setBusy(false);
    }
  };

  if (loading) {
    return (
      <div className="app-shell">
        <div className="glass-card hero-card">
          <div className="status-ring">
            <div className="status-ring-inner">
              <div className="status-dot" />
            </div>
          </div>
          <h1 className="hero-title">Загрузка Verge VPN</h1>
          <p className="hero-sub">Проверяем статус подписки и доступные ноды...</p>
        </div>
      </div>
    );
  }

  const sub = me?.subscription;
  const isActive = Boolean(sub?.active);
  const isProv = sub?.status === 'provisioning';

  return (
    <div className="app-shell">
      {toast && <div className={`toast ${toast.isError ? 'error' : ''}`}>{toast.text}</div>}

      <header className="topbar">
        <div className="brand-mark">
          <div className="brand-icon">
            <ShieldIcon size={20} />
          </div>
          <div>
            <div className="brand-title">Verge VPN</div>
            <div className="brand-sub">SABLE v1 · Kestrel v6</div>
          </div>
        </div>
        <span className={`pill-badge ${sub?.plan === 'pro_personal' ? 'amber' : 'cobalt'}`}>
          {isActive ? sub?.plan_label : 'Нет подписки'}
        </span>
      </header>

      {tab === 'home' && me && sub && (
        <div className="stack-md">
          <section className="glass-card hero-card">
            <div className={`status-ring ${isProv ? 'provisioning' : isActive ? 'active' : ''}`}>
              <div className="status-ring-inner">
                <div className={`status-dot ${isProv ? 'provisioning' : isActive ? 'active' : ''}`} />
                <span style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 4 }}>
                  {isProv ? 'Запуск' : isActive ? 'Активен' : 'Выкл'}
                </span>
              </div>
            </div>

            <div>
              <h1 className="hero-title">
                {isProv
                  ? 'Разворачиваем личный сервер'
                  : isActive
                  ? `Активен до ${sub.expires_label || '-'}`
                  : 'Подключение не активно'}
              </h1>
              <p className="hero-sub">
                {isProv
                  ? 'Обычно 60-90 секунд. После запуска кнопка подключения откроется сама.'
                  : isActive
                  ? `Определено устройство: ${OS_LABEL[os]}. Подключение в 1 клик.`
                  : 'Собственный C99-протокол с маскировкой под TLS 1.3 и резервный VLESS+REALITY.'}
              </p>
            </div>

            <div className="stat-grid tabular">
              <div className="stat-cell">
                <div className="stat-label">Тариф</div>
                <div className="stat-value">{isActive ? (sub.plan === 'pro_personal' ? 'Pro' : sub.plan === 'trial' ? 'Триал' : 'Standard') : '-'}</div>
              </div>
              <div className="stat-cell">
                <div className="stat-label">Устройства</div>
                <div className="stat-value">{isActive ? `${sub.devices_used} / ${sub.device_limit}` : '0 / 0'}</div>
              </div>
              <div className="stat-cell">
                <div className="stat-label">Локация</div>
                <div className="stat-value">{sub.node_location_ru || 'Авто'}</div>
              </div>
            </div>

            <button className="btn btn-primary" onClick={handleConnect} disabled={busy}>
              {isActive ? `Подключить (${OS_LABEL[os]})` : 'Выбрать тариф'}
            </button>
            {!isActive && !me.user.trial_used && (
              <button className="btn btn-ghost" onClick={handleTrial} disabled={busy}>
                Активировать 24 ч бесплатно
              </button>
            )}
          </section>

          <section className="glass-card">
            <h2 className="section-title">Локация подключения</h2>
            <div className="location-row">
              {(catalog?.locations || []).map((loc) => (
                <button
                  key={loc.code}
                  className={`loc-chip ${me.user.preferred_location === loc.code ? 'selected' : ''}`}
                  onClick={() => handleSelectLocation(loc.code)}
                >
                  {loc.short}
                </button>
              ))}
            </div>
          </section>
        </div>
      )}

      {tab === 'tariffs' && me && catalog && (
        <div className="stack-md">
          {!me.user.trial_used && (
            <button className="btn btn-primary" onClick={handleTrial} disabled={busy}>
              Активировать 24 ч бесплатно (0 ₽)
            </button>
          )}

          <div className="segmented">
            <button
              className={`seg-btn ${planGroup === 'standard' ? 'active' : ''}`}
              onClick={() => {
                haptic('select');
                setPlanGroup('standard');
                setSelectedTariff('std_6m');
              }}
            >
              Standard
            </button>
            <button
              className={`seg-btn ${planGroup === 'pro_personal' ? 'active' : ''}`}
              onClick={() => {
                haptic('select');
                setPlanGroup('pro_personal');
                setSelectedTariff('pro_3m');
              }}
            >
              Pro · Личный сервер
            </button>
          </div>

          <div className="tariff-list">
            {visibleTariffs.map((t) => (
              <button
                key={t.code}
                className={`tariff-card ${t.is_best ? 'best' : ''} ${selectedTariff === t.code ? 'selected' : ''}`}
                onClick={() => {
                  haptic('select');
                  setSelectedTariff(t.code);
                }}
              >
                <div className="tariff-meta">
                  <div className="tariff-name">
                    <span>{t.duration_label}</span>
                    {t.discount_pct > 0 && (
                      <span className={`pill-badge ${t.plan === 'pro_personal' ? 'amber' : ''}`}>
                        -{t.discount_pct}%
                      </span>
                    )}
                    {t.is_best && <span className="pill-badge">Выгодно</span>}
                  </div>
                  <div className="tariff-sub">{t.subtitle}</div>
                </div>
                <div className="tariff-price tabular">{formatRub(t.price_rub)}</div>
              </button>
            ))}
          </div>

          <section className="glass-card stack-sm">
            <h2 className="section-title" style={{ marginBottom: 2 }}>Промокод</h2>
            <div className="input-row">
              <input
                className="text-input"
                placeholder="Введи код (если есть)"
                value={promoInput}
                onChange={(e) => setPromoInput(e.target.value)}
              />
              <button className="btn btn-ghost" style={{ width: 'auto', minHeight: 44 }} onClick={handlePromo} disabled={busy}>
                Применить
              </button>
            </div>
          </section>

          <section className="glass-card stack-sm">
            <h2 className="section-title" style={{ marginBottom: 2 }}>Способ оплаты</h2>
            <div className="provider-row">
              {catalog.providers.map((p) => (
                <button
                  key={p.id}
                  className={`loc-chip ${selectedProvider === p.id ? 'selected' : ''}`}
                  style={{ width: '100%', padding: '0 14px', textAlign: 'left' }}
                  onClick={() => {
                    haptic('select');
                    setSelectedProvider(p.id);
                  }}
                >
                  {p.label}
                </button>
              ))}
            </div>
            <button className="btn btn-primary" onClick={() => handleCreateOrder(false)} disabled={busy}>
              Оформить выбранный тариф
            </button>
          </section>
        </div>
      )}

      {tab === 'gifts' && me && (
        <div className="stack-md">
          <section className="glass-card stack-sm">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h2 className="section-title" style={{ margin: 0 }}>Подарочный сертификат</h2>
              <span className="pill-badge amber">Подарок</span>
            </div>
            <p className="muted">
              После оплаты бот сгенерирует ссылку вида t.me/...?start=gift_CODE - её можно переслать другу в 1 клик.
            </p>
            <button className="btn btn-primary" onClick={() => handleCreateOrder(true)} disabled={busy}>
              Купить выбранный тариф в подарок
            </button>
          </section>

          <section className="glass-card stack-sm">
            <h2 className="section-title" style={{ marginBottom: 2 }}>Пригласи друга</h2>
            <p className="muted">
              После первой оплаты друга тебе автоматически начислится +{me.referral.bonus_days_per_friend} дней подписки.
            </p>
            <div className="stat-grid tabular">
              <div className="stat-cell">
                <div className="stat-label">Приглашено</div>
                <div className="stat-value">{me.referral.invited_count}</div>
              </div>
              <div className="stat-cell">
                <div className="stat-label">Оплатили</div>
                <div className="stat-value">{me.referral.rewarded_count}</div>
              </div>
              <div className="stat-cell">
                <div className="stat-label">Бонус дн.</div>
                <div className="stat-value">+{me.referral.bonus_days_earned}</div>
              </div>
            </div>
            <div className="mono-box">{me.referral.link}</div>
            <button className="btn btn-ghost" onClick={() => copyText(me.referral.link, 'Реферальная ссылка')}>
              <CopyIcon /> Скопировать ссылку
            </button>
            <button
              className="btn btn-primary"
              onClick={() =>
                openExternal(
                  `https://t.me/share/url?url=${encodeURIComponent(me.referral.link)}&text=${encodeURIComponent('Verge VPN на собственном протоколе SABLE')}`
                )
              }
            >
              Поделиться в Telegram
            </button>
          </section>
        </div>
      )}

      {tab === 'help' && me && sub && (
        <div className="stack-md">
          {sub.active && sub.vless_sub_url && (
            <section className="glass-card stack-sm">
              <h2 className="section-title" style={{ marginBottom: 2 }}>Ссылки подключения</h2>
              <div className="mono-box">{sub.vless_sub_url}</div>
              <button className="btn btn-ghost" onClick={() => copyText(sub.vless_sub_url || '', 'URL подписки')}>
                <CopyIcon /> Скопировать URL подписки
              </button>
              <button className="btn btn-danger" onClick={handleRotate} disabled={busy}>
                Перевыпустить ключи
              </button>
            </section>
          )}

          <section className="glass-card stack-sm">
            <h2 className="section-title" style={{ marginBottom: 2 }}>Инструкции по устройствам</h2>
            <button className="btn btn-ghost" onClick={() => openExternal(me.links.macos_dmg_url)}>
              macOS · Скачать Verge.dmg
            </button>
            <button className="btn btn-ghost" onClick={() => openExternal(me.links.happ_appstore_url)}>
              iPhone / iPad · Установить Happ
            </button>
            <button className="btn btn-ghost" onClick={() => openExternal(me.links.ios_early_access_url)}>
              VIP Early Access · Verge.ipa
            </button>
            <button className="btn btn-ghost" onClick={() => openExternal(me.links.v2raytun_android_url)}>
              Android · Установить v2RayTun
            </button>
            <button className="btn btn-ghost" onClick={() => openExternal(me.links.hiddify_windows_url)}>
              Windows · Скачать Hiddify
            </button>
          </section>

          <section className="glass-card">
            <h2 className="section-title">История платежей</h2>
            {me.orders.length === 0 ? (
              <p className="muted">Платежей пока нет.</p>
            ) : (
              me.orders.map((o) => (
                <div key={o.order_id} className="order-item tabular">
                  <div>
                    <div style={{ fontWeight: 600 }}>{o.order_id}</div>
                    <div className="brand-sub">{o.tariff_code} · {o.provider}</div>
                  </div>
                  <div style={{ textAlign: 'right' }}>
                    <div style={{ fontWeight: 600 }}>{formatRub(o.amount_rub)}</div>
                    <div className="brand-sub">{o.status === 'paid' ? 'Оплачен' : 'Ожидание'}</div>
                  </div>
                </div>
              ))
            )}
          </section>

          <button className="btn btn-primary" onClick={() => openExternal(me.links.support_url)}>
            Написать в поддержку
          </button>
        </div>
      )}

      <nav className="tabbar" aria-label="Навигация">
        <button className={`tab-btn ${tab === 'home' ? 'active' : ''}`} onClick={() => { haptic('select'); setTab('home'); }}>
          <HomeIcon size={20} />
          <span>Главная</span>
        </button>
        <button className={`tab-btn ${tab === 'tariffs' ? 'active' : ''}`} onClick={() => { haptic('select'); setTab('tariffs'); }}>
          <LayersIcon size={20} />
          <span>Тарифы</span>
        </button>
        <button className={`tab-btn ${tab === 'gifts' ? 'active' : ''}`} onClick={() => { haptic('select'); setTab('gifts'); }}>
          <GiftIcon size={20} />
          <span>Подарки</span>
        </button>
        <button className={`tab-btn ${tab === 'help' ? 'active' : ''}`} onClick={() => { haptic('select'); setTab('help'); }}>
          <HelpIcon size={20} />
          <span>Помощь</span>
        </button>
      </nav>
    </div>
  );
}
