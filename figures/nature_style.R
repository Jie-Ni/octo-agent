# Shared Nature-figure style (after Yuan1z0825/nature-skills :: design-theory).
# Arial sans, journal-final 7-9 pt; top/right spines OFF; no grid; frameless
# legend; one hero family (method) + cool baselines; green/red reserved for
# gains/drops; the SAME object keeps the SAME hue across every figure.

nat_blue  <- "#0F4D92"; nat_blue2 <- "#3775BA"; nat_teal <- "#42949E"
nat_violet<- "#9A4D8E"; nat_bmid  <- "#7884B4"; nat_bsoft<- "#B4C0E4"
nat_grey  <- "#767676"; nat_greyd <- "#4D4D4D"; nat_ink  <- "#272727"
nat_gain  <- "#2E9E44"; nat_drop  <- "#E53935"

# Backends — consistent across ALL figures, family-encoded
# (Qwen = blues, Llama = teals, Mistral = violet).
pal_backend <- c(
  "Qwen2.5-72B"        = "#0F4D92", "Qwen2.5-14B"        = "#7884B4",
  "Llama-3.3-70B BF16" = "#42949E", "Llama-3.3-70B AWQ"  = "#8FBDC2",
  "Mistral-Large-2411" = "#9A4D8E",
  "Qwen-72B" = "#0F4D92", "Qwen-14B" = "#7884B4",
  "Llama-70B BF16" = "#42949E", "Llama-70B AWQ" = "#8FBDC2",
  "Mistral-Large" = "#9A4D8E")

# Baseline vs gated method: neutral baselines, hero-blue Octo.
pal_grp <- c("Baseline" = "#767676", "Octo (gated)" = "#0F4D92")

theme_nature <- function(base_size = 8) {
  theme_classic(base_size = base_size, base_family = "sans") +
    theme(
      plot.title    = element_text(face = "bold", size = base_size + 1.8, colour = "#272727",
                                   hjust = 0, margin = margin(b = 3)),
      plot.subtitle = element_text(size = base_size - 0.4, colour = "#4D4D4D",
                                   hjust = 0, margin = margin(b = 6)),
      axis.title    = element_text(face = "bold", size = base_size, colour = "#272727"),
      axis.text     = element_text(size = base_size - 1, colour = "#4D4D4D"),
      axis.line     = element_line(linewidth = 0.5, colour = "#272727"),
      axis.ticks    = element_line(linewidth = 0.4, colour = "#272727"),
      panel.grid    = element_blank(),
      legend.position = "right", legend.background = element_blank(),
      legend.key = element_blank(),
      legend.title  = element_text(size = base_size - 0.4, face = "bold", colour = "#272727"),
      legend.text   = element_text(size = base_size - 1, colour = "#4D4D4D"),
      strip.background = element_blank(),
      strip.text    = element_text(face = "bold", size = base_size + 0.5, colour = "#0F4D92",
                                   margin = margin(2, 0, 4, 0)),
      plot.margin   = margin(7, 9, 5, 7))
}
