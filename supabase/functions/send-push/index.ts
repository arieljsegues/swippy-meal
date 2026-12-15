import { createHash, timingSafeEqual } from "node:crypto";
import { createClient } from "npm:@supabase/supabase-js@2.118.0";
import webPush from "npm:web-push@3.6.7";

type Delivery = {
  id: string;
  subscription: { endpoint: string; keys: { p256dh: string; auth: string } };
  event_key: string;
  payload: { title: string; body: string; section: string };
  attempts: number;
};

function digest(value: string) {
  return createHash("sha256").update(value).digest();
}

function supportsEndpoint(endpoint: string) {
  const url = new URL(endpoint);
  return url.protocol === "https:" && !url.port && !url.username && !url.password &&
    /^(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|([a-z0-9-]+\.)*push\.apple\.com)$/.test(url.hostname);
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  const token = Deno.env.get("SWIPPY_PUSH_WORKER_TOKEN");
  if (!token || !timingSafeEqual(digest(token), digest(request.headers.get("X-Swippy-Push-Token") ?? ""))) {
    return new Response(null, { status: 401 });
  }

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const subject = Deno.env.get("SWIPPY_VAPID_SUBJECT");
  const publicKey = Deno.env.get("SWIPPY_VAPID_PUBLIC");
  const privateKey = Deno.env.get("SWIPPY_VAPID_PRIVATE");
  if (!url || !serviceKey || !subject || !publicKey || !privateKey) {
    return Response.json({ error: "Missing push configuration" }, { status: 500 });
  }

  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data, error } = await db.rpc("claim_push_deliveries");
  if (error) return Response.json({ error: "Could not claim deliveries" }, { status: 500 });

  const results = await Promise.all((data as Delivery[]).map(async (delivery) => {
    let status: number;
    try {
      if (!supportsEndpoint(delivery.subscription.endpoint)) {
        status = 400;
      } else {
        const tag = digest(delivery.event_key).toString("base64url").slice(0, 32);
        const result = await webPush.sendNotification(
          delivery.subscription,
          JSON.stringify({ ...delivery.payload, tag }),
          { TTL: 900, timeout: 8000, topic: tag, vapidDetails: { subject, publicKey, privateKey } },
        );
        status = result.statusCode;
      }
    } catch (failure) {
      status = (failure as { statusCode?: number } | null)?.statusCode ?? 503;
    }

    const { error: finishError } = await db.rpc("finish_push_delivery", {
      delivery_id: delivery.id,
      attempt: delivery.attempts,
      status_code: status,
    });
    return !finishError;
  }));
  const recorded = results.filter(Boolean).length;
  return Response.json({ claimed: results.length, recorded }, { status: recorded === results.length ? 200 : 500 });
});
