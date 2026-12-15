/* global clients */
self.addEventListener("push", (event) => {
  const { title, body, section, tag } = event.data.json();
  event.waitUntil(self.registration.showNotification(title, {
    body,
    tag,
    icon: new URL("icon-192.png", self.registration.scope).href,
    data: { section },
  }));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const url = new URL(self.registration.scope);
  if (event.notification.data?.section === "shopping") {
    url.searchParams.set("section", "shopping");
  }
  event.waitUntil(clients.openWindow(url.href));
});
