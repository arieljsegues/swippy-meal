import { supabase } from "@/lib/supabase/client";

export async function getPushSubscription() {
  if (!("serviceWorker" in navigator) || !("PushManager" in window)) return null;
  const registration = await navigator.serviceWorker.getRegistration();
  if (!registration?.active?.scriptURL.endsWith("/push-worker.js")) return null;
  return registration.pushManager.getSubscription();
}

export async function disablePush() {
  const subscription = await getPushSubscription();
  if (!subscription) return;
  const { error } = await supabase.rpc("remove_push_device", { device_endpoint: subscription.endpoint });
  if (error) throw error;
  await subscription.unsubscribe();
}
