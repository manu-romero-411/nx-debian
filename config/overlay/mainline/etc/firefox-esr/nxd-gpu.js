// Firefox keeps the GM20B (Tegra, not on PCI) out of its allowlist and draws
// in software. The session gives it zink on NVK, which works: use it.
// Default preferences, so about:config can still change them.
pref("gfx.webrender.all", true);
pref("layers.acceleration.force-enabled", true);
pref("webgl.force-enabled", true);
