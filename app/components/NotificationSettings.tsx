"use client";

import { useState } from "react";
import { createPortal } from "react-dom";
import { Bell } from "lucide-react";
import { disablePush, getPushSubscription } from "@/lib/push";
import { supabase } from "@/lib/supabase/client";
import Modal from "./Modal";

type Settings = {
  public_key: string | null;
  device: { morning: boolean; extras: boolean } | null;
};

function decodeKey(key: string) {
  const padded = key.padEnd(Math.ceil(key.length / 4) * 4, "=");
  return Uint8Array.from(atob(padded.replace(/-/g, "+").replace(/_/g, "/")), (char) =>
    char.charCodeAt(0),
  );
}

export default function NotificationSettings() {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [settings, setSettings] = useState<Settings | null>(null);
  const [message, setMessage] = useState("");

  async function run(action: () => Promise<void>) {
    setBusy(true);
    setMessage("");
    try {
      await action();
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "No se pudo completar la operación. Inténtalo de nuevo.");
    } finally {
      setBusy(false);
    }
  }

  async function showSettings() {
    setSettings(null);
    setOpen(true);
    await run(async () => {
      if (!("serviceWorker" in navigator && "PushManager" in window && "Notification" in window)) {
        throw new Error("En iPhone o iPad, añade la web a la pantalla de inicio y ábrela desde su icono (iOS 16.4 o posterior). En Android, abre la web en Chrome.");
      }
      const subscription = await getPushSubscription();
      const { data, error } = await supabase.rpc("get_push_settings", {
        device_endpoint: subscription?.endpoint ?? null,
      });
      if (error) throw new Error("Los avisos aún no están disponibles. Si ya se han configurado, comprueba el acceso de tu cuenta.");
      setSettings(data as Settings);
    });
  }

  async function save(morning: boolean, extras: boolean, enable = false) {
    const key = settings?.public_key;
    if (!key) return;
    let subscription: PushSubscription | null;
    if (enable) {
      if (await Notification.requestPermission() !== "granted") {
        throw new Error("Permite las notificaciones de Swippy Meal en los ajustes del dispositivo.");
      }
      const manifest = document.querySelector<HTMLLinkElement>('link[rel="manifest"]');
      if (!manifest) throw new Error("No se encontró el manifiesto de la app.");
      await navigator.serviceWorker.register(new URL("push-worker.js", manifest.href));
      const registration = await navigator.serviceWorker.ready;
      subscription = await registration.pushManager.getSubscription()
        ?? await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: decodeKey(key) });
    } else {
      subscription = await getPushSubscription();
    }
    if (!subscription) throw new Error("Activa de nuevo los avisos en este dispositivo.");
    const { error } = await supabase.rpc("save_push_device", {
      subscription: subscription.toJSON(),
      morning_enabled: morning,
      extras_enabled: extras,
    });
    if (error) throw new Error("No se pudieron guardar los avisos. Comprueba el acceso de tu cuenta.");
    setSettings({ public_key: key, device: { morning, extras } });
  }

  const device = settings?.device;
  return (
    <>
      <button type="button" aria-label="Notificaciones" onClick={showSettings}
        className="flex h-9 w-9 items-center justify-center rounded-full text-stone-800 hover:bg-white/20">
        <Bell size={19} aria-hidden="true" />
      </button>
      {open && createPortal(
        <Modal onClose={() => { if (!busy) setOpen(false); }} labelledBy="push-settings-heading">
          <div className="flex items-center justify-between gap-4">
            <h2 id="push-settings-heading" className="font-semibold text-stone-900">Notificaciones</h2>
            <button type="button" disabled={busy} onClick={() => setOpen(false)} className="text-sm text-stone-700">Cerrar</button>
          </div>
          {device && (
            <div className="mt-4 grid gap-3 text-sm text-stone-800">
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={device.morning} disabled={busy}
                  onChange={(event) => void run(() => save(event.target.checked, device.extras))} />
                Recordatorio de las 08:00
              </label>
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={device.extras} disabled={busy}
                  onChange={(event) => void run(() => save(device.morning, event.target.checked))} />
                Artículos añadidos a la compra
              </label>
              <button type="button" disabled={busy} className="text-left font-medium underline"
                onClick={() => void run(async () => {
                  const subscription = await getPushSubscription();
                  if (!subscription) throw new Error("Activa de nuevo los avisos en este dispositivo.");
                  const { error } = await supabase.rpc("queue_push_test", { device_endpoint: subscription.endpoint });
                  if (error) throw new Error("No se pudo programar el aviso de prueba.");
                  setMessage("Aviso de prueba en cola. Puede tardar hasta un minuto.");
                })}>Enviar aviso de prueba</button>
              <button type="button" disabled={busy} className="text-left underline"
                onClick={() => void run(async () => {
                  await disablePush();
                  setSettings({ public_key: settings.public_key, device: null });
                })}>Desactivar en este dispositivo</button>
            </div>
          )}
          {settings?.public_key && !device && (
            <button type="button" disabled={busy} onClick={() => void run(() => save(true, true, true))}
              className="mt-4 self-start rounded-xl bg-[#293d30] px-4 py-2 text-sm font-medium text-white disabled:opacity-50">
              Activar notificaciones
            </button>
          )}
          <p role="status" className="mt-3 text-sm text-stone-700">
            {busy ? "Un momento…" : message || (settings && !settings.public_key ? "Los avisos aún no están configurados." : "")}
          </p>
        </Modal>,
        document.body,
      )}
    </>
  );
}
