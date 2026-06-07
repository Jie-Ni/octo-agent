#!/usr/bin/env Rscript
# Fig 8 -- "The Collapsing Fan": cross-backend HR across the seven configs.
# The cross-backend spread fans wide at B1 (42.5 pp) and clamps to a 1.5 pp
# band at Octo-Full -- a ~28x endpoint reduction (NOT a smooth monotone funnel:
# per-config spreads are 42.5/7.6/20.8/3.8/3.6/29.0/1.5 pp). REAL values from
# real_metrics_v3.json. Family-grouped palette pre-empts the "they converge
# because they are similar" objection (2 families, 3 scales, 5x params).
#
# Integrity: Llama-BF16 Octo-LV-only = n/a -> line breaks (no interpolation);
# Qwen-14B Octo-LV-only HR=0.0 is a REAL collapse (0 claims emitted) -> kept and
# flagged, because it shows LV-alone over-abstains on the weak model.

suppressPackageStartupMessages({
  library(ggplot2); library(jsonlite); library(dplyr); library(scales); library(patchwork); library(ggrepel)
})
source("nature_style.R")

m  <- fromJSON("real_metrics_v3.json", simplifyVector = FALSE)
mt <- m$main_table
cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_lab   <- c("B1","B2","B3","B4","Octo-CA","Octo-LV","Octo-Full")
names(cfg_lab) <- cfg_order
be_keys <- c("qwen","llama","mistral_awq","qwen_14b")
be_lab  <- c(qwen = "Qwen2.5-72B", llama = "Llama-3.3-70B BF16",
             mistral_awq = "Mistral-Large-2411", qwen_14b = "Qwen2.5-14B")

rows <- list()
for (bk in be_keys) for (cfg in cfg_order) {
  v  <- mt[[bk]][[cfg]]
  hr <- if (!is.null(v) && !is.null(v$HR)) v$HR else NA_real_
  nn <- if (!is.null(v) && !is.null(v$n))  v$n  else NA_integer_
  # (Llama-BF16 Octo-LV-only now judged: job 54503, n=2605/5seeds -> real value)
  rows[[length(rows)+1]] <- data.frame(backend = unname(be_lab[bk]), config = cfg,
                                        cx = which(cfg_order == cfg), HR = hr, n = nn,
                                        stringsAsFactors = FALSE)
}
d <- do.call(rbind, rows)
d$backend <- factor(d$backend, levels = unname(be_lab))
# real_metrics_v3.json mistral_awq is STALE (earlier partial run, n varies);
# override HR with the manuscript's authoritative full-grid Mistral values
# (n=5613) -- HANDOVER: "tex 0.264 correct".
mist_hr <- c(B1=0.930, B2=0.478, B3=0.813, B4=0.938,
             octo_ca_only=0.319, octo_lv_only=0.259, octo_full=0.264)
for (cc in names(mist_hr))
  d$HR[as.character(d$backend) == unname(be_lab["mistral_awq"]) & d$config == cc] <- mist_hr[[cc]]
dok <- d[!is.na(d$HR), ]
# collapse flag for Qwen-14B Octo-LV-only (HR=0, 0 claims)
d$collapse <- (d$config == "octo_lv_only" & d$backend == "Qwen2.5-14B")

sp <- dok %>% group_by(cx) %>% summarise(lo = min(HR), hi = max(HR),
                                          spread = hi - lo, .groups = "drop")
xb1 <- 1; xfull <- 7
sb1 <- sp$spread[sp$cx == xb1] * 100; sfull <- sp$spread[sp$cx == xfull] * 100

# Unified Nature backend palette (family-encoded: Qwen = two blues, Llama = teal, Mistral = violet)
pal <- pal_backend[c("Qwen2.5-72B","Qwen2.5-14B","Llama-3.3-70B BF16","Mistral-Large-2411")]
lt  <- c("Qwen2.5-72B" = "solid", "Qwen2.5-14B" = "solid",
         "Llama-3.3-70B BF16" = "21", "Mistral-Large-2411" = "12")

base_layers <- function(pt_size = 2.4) {
  list(
    geom_ribbon(data = sp, aes(x = cx, ymin = lo, ymax = hi), inherit.aes = FALSE,
                fill = "grey75", alpha = 0.30),
    geom_line(aes(group = backend, colour = backend, linetype = backend), linewidth = 0.75),
    geom_point(aes(colour = backend, shape = backend), size = pt_size, fill = "white", stroke = 0.9),
    scale_colour_manual(values = pal, name = NULL),
    scale_linetype_manual(values = lt, guide = "none"),
    scale_shape_manual(values = c("Qwen2.5-72B" = 21, "Qwen2.5-14B" = 24,
                                  "Llama-3.3-70B BF16" = 22, "Mistral-Large-2411" = 23), name = NULL)
  )
}

main <- ggplot(dok, aes(x = cx, y = HR)) +
  annotate("rect", xmin = xfull - 0.45, xmax = xfull + 0.45, ymin = -Inf, ymax = Inf,
           fill = nat_gain, alpha = 0.06) +
  base_layers() +
  # endpoint spread braces
  annotate("segment", x = xb1 - 0.28, xend = xb1 - 0.28,
           y = sp$lo[sp$cx==xb1], yend = sp$hi[sp$cx==xb1], colour = nat_drop, linewidth = 0.6,
           arrow = arrow(ends = "both", length = unit(0.045, "in"))) +
  annotate("text", x = xb1 - 0.34, y = mean(c(sp$lo[sp$cx==xb1], sp$hi[sp$cx==xb1])),
           label = sprintf("fan\n%.1f pp", sb1), hjust = 1, vjust = 0.5, size = 2.7,
           colour = nat_drop, lineheight = 0.85, fontface = "bold") +
  annotate("text", x = xfull, y = 0.46, label = sprintf("clamped to\n%.1f pp band", sfull),
           hjust = 0.5, size = 2.7, colour = nat_gain, lineheight = 0.85, fontface = "bold") +
  annotate("segment", x = xfull, xend = xfull, y = 0.41, yend = 0.285, colour = nat_gain,
           linewidth = 0.4, arrow = arrow(length = unit(0.045, "in"))) +
  # flag the Qwen-14B Octo-LV-only collapse
  annotate("text", x = 6, y = 0.05, label = "14B LV-only:\ncollapse (0 claims)", hjust = 0.5,
           size = 2.2, colour = "grey45", lineheight = 0.85, fontface = "italic") +
  scale_x_continuous(breaks = 1:7, labels = cfg_lab[cfg_order], expand = expansion(mult = c(0.17, 0.04))) +
  scale_y_continuous(limits = c(0, 1.0), breaks = seq(0, 1, 0.2), minor_breaks = seq(0, 1, 0.1)) +
  labs(title = "Cross-backend hallucination rate: fanned at B1 (42.6 pp), clamped at Octo-Full (1.5 pp)",
       x = "Configuration (baselines → Octo ablations → full)", y = "Hallucination rate (HR)") +
  theme_nature(9) +
  theme(plot.title = element_text(face = "bold", size = 9.2, hjust = 0, margin = margin(b = 6)),
        legend.position = c(0.012, 0.03), legend.justification = c(0, 0),
        legend.background = element_rect(fill = alpha("white", 0.92), colour = NA),
        legend.key.size = unit(0.30, "cm"), legend.key.width = unit(0.7, "cm"),
        legend.text = element_text(size = 7.3))

# Zoomed inset: prove the Octo-Full band is a real 1.5 pp sliver
dfull <- dok[dok$cx == xfull, ]
inset <- ggplot(dfull, aes(x = 1, y = HR)) +
  annotate("rect", xmin = -Inf, xmax = Inf, ymin = min(dfull$HR), ymax = max(dfull$HR),
           fill = nat_gain, alpha = 0.12) +
  geom_point(aes(colour = backend, shape = backend), size = 2.6, fill = "white", stroke = 0.9) +
  geom_text_repel(aes(label = sprintf("%.3f", HR)), direction = "y", nudge_x = 0.30, hjust = 0,
                  size = 2.3, colour = "grey25", segment.size = 0.2, segment.colour = "grey70",
                  min.segment.length = 0, box.padding = 0.28, max.overlaps = Inf) +
  scale_colour_manual(values = pal, guide = "none") +
  scale_shape_manual(values = c("Qwen2.5-72B" = 21, "Qwen2.5-14B" = 24,
                                "Llama-3.3-70B BF16" = 22, "Mistral-Large-2411" = 23), guide = "none") +
  scale_x_continuous(limits = c(0.8, 2.05)) +
  scale_y_continuous(limits = c(0.245, 0.274), breaks = c(0.25, 0.26, 0.27)) +
  labs(title = "Octo-Full (zoom)", x = NULL, y = NULL) +
  theme_classic(base_size = 7) +
  theme(plot.title = element_text(size = 7, face = "bold", margin = margin(b = 2)),
        axis.text.x = element_blank(), axis.ticks.x = element_blank(),
        axis.text.y = element_text(size = 6.2), plot.background = element_rect(fill = "white", colour = "grey60"),
        plot.margin = margin(2, 3, 2, 2))

p <- main + inset_element(inset, left = 0.62, bottom = 0.52, right = 0.995, top = 0.995)

W <- 7.2; H <- 4.0
ggsave("fig8_hr_convergence.pdf", p, device = cairo_pdf, width = W, height = H, units = "in", bg = "white")
ggsave("fig8_hr_convergence.png", p, device = "png", width = W, height = H, units = "in", dpi = 300, bg = "white")
cat("WROTE fig8 ; spread pp:", paste(sprintf("%s=%.1f", cfg_lab[cfg_order], sp$spread*100), collapse=" "), "\n")
