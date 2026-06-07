#!/usr/bin/env Rscript
# Fig 3 — Baseline-plus-Octo main comparison, TWO measured backends
# (Qwen2.5-72B + Llama-3.3-70B BF16), REAL values from real_metrics_v3.json.
# Replaces the old matplotlib fig3 (forecast mock data, mislabeled "n=721",
# collapsed panel-d trade-off). Lancet / ggsci style, matches figs 6/7/24-28.
# Panels: (a) HR  (b) SR  (c) latency (xB1)  (d) HR-SR trade-off.

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork); library(jsonlite)
  library(dplyr); library(tidyr); library(scales); library(ggsci); library(ggrepel)
})
source("nature_style.R")

metrics_path <- "real_metrics_v3.json"
out_dir <- "."
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
m  <- fromJSON(metrics_path, simplifyVector = FALSE)
mt <- m$main_table

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_two   <- c("B1\nDirect","B2\nCoVe","B3\nHier.","B4\nDebate",
               "Octo\nCA","Octo\nLV","Octo\nFull")
names(cfg_two) <- cfg_order
cfg_short <- c(B1="B1", B2="B2", B3="B3", B4="B4",
               octo_ca_only="O-CA", octo_lv_only="O-LV", octo_full="O-Full")

be_keys   <- c("qwen","llama")
be_labels <- c(qwen="Qwen2.5-72B", llama="Llama-3.3-70B BF16")
be_pal <- pal_backend[c("Qwen2.5-72B","Llama-3.3-70B BF16")]

# ---- Long table from real main_table -------------------------------------
rows <- list()
for (bk in be_keys) for (cfg in cfg_order) {
  v <- mt[[bk]][[cfg]]
  if (is.null(v)) {
    rows[[length(rows)+1]] <- data.frame(
      backend = unname(be_labels[bk]), config = cfg,
      HR = NA_real_, SR = NA_real_, Lat = NA_real_, n = 0, status = "na",
      stringsAsFactors = FALSE)
  } else {
    n  <- if (!is.null(v$n)) v$n else 0
    st <- if (!is.null(v$n_seeds_unique) && v$n_seeds_unique == 1) "prelim" else "ok"
    rows[[length(rows)+1]] <- data.frame(
      backend = unname(be_labels[bk]), config = cfg,
      HR  = if (!is.null(v$HR))      v$HR      else NA_real_,
      SR  = if (!is.null(v$SR))      v$SR      else NA_real_,
      Lat = if (!is.null(v$Lat_x_B1)) v$Lat_x_B1 else NA_real_,
      n = n, status = st, stringsAsFactors = FALSE)
  }
}
d <- do.call(rbind, rows)
d$config  <- factor(d$config, levels = cfg_order)
d$backend <- factor(d$backend, levels = unname(be_labels))

# ---- Shared Nature theme -------------------------------------------------
theme_l <- function(base_size = 9, legend = TRUE) {
  th <- theme_nature(base_size) + theme(axis.title.x = element_blank())
  if (!legend) th <- th + theme(legend.position = "none")
  th
}

# ---- Bar panels (a HR, b SR) --------------------------------------------
bar_panel <- function(metric, ylab, ttl, leg = TRUE) {
  dd <- d; dd$val <- dd[[metric]]
  dd$val_plot <- ifelse(is.na(dd$val), 0, dd$val)
  ok <- dd[dd$status != "na", ]
  na <- dd[dd$status == "na", ]
  prelim <- ok[ok$status == "prelim", ]
  p <- ggplot(ok, aes(x = config, y = val_plot, fill = backend)) +
    geom_col(position = position_dodge2(width = 0.8, preserve = "single"),
             width = 0.74, colour = "white", linewidth = 0.2)
  if (nrow(na) > 0) p <- p +
    geom_col(data = transform(na, val_plot = 0.04),
             position = position_dodge2(width = 0.8, preserve = "single"),
             width = 0.74, fill = "#D9D9D9", colour = "#8C8C8C",
             linewidth = 0.2, show.legend = FALSE) +
    geom_text(data = na, aes(y = 0.10), label = "n/a",
              position = position_dodge2(width = 0.8, preserve = "single"),
              size = 2.1, colour = "grey40", family = "sans")
  if (nrow(prelim) > 0) p <- p +
    geom_text(data = prelim, label = "†",
              position = position_dodge2(width = 0.8, preserve = "single"),
              vjust = -0.2, size = 2.8, colour = "grey25", family = "sans")
  p +
    scale_fill_manual(values = be_pal) +
    scale_x_discrete(labels = cfg_two[cfg_order]) +
    scale_y_continuous(limits = c(0, 1.04), breaks = seq(0, 1, 0.2),
                       minor_breaks = seq(0, 1, 0.1), expand = c(0, 0)) +
    labs(title = ttl, y = ylab) + theme_l(legend = leg)
}

p_a <- bar_panel("HR", "Hallucination rate (HR)", "a   HR", leg = TRUE)
p_b <- bar_panel("SR", "Task success rate (SR)", "b   SR", leg = FALSE)

# ---- Panel c: latency ----------------------------------------------------
dd_lat <- d[d$status != "na" & !is.na(d$Lat), ]
p_c <- ggplot(dd_lat, aes(x = config, y = Lat, fill = backend)) +
  geom_col(position = position_dodge2(width = 0.8, preserve = "single"),
           width = 0.74, colour = "white", linewidth = 0.2) +
  scale_fill_manual(values = be_pal) +
  scale_x_discrete(labels = cfg_two[cfg_order]) +
  scale_y_continuous(limits = c(0, 70), breaks = seq(0, 60, 20),
                     minor_breaks = seq(0, 70, 10), expand = c(0, 0)) +
  labs(title = "c   Mean latency per query", y = "Latency (× B1)") +
  theme_l(legend = FALSE)

# ---- Panel d: HR-SR trade-off -------------------------------------------
dt <- d[d$status != "na" & !is.na(d$HR) & !is.na(d$SR), ]
# Nature semantic: baselines recede in a cool blue-grey ramp; Octo configs pop
# in the hero-blue family (full = darkest), matching Octo = hero blue elsewhere.
cfg_col <- c(B1 = "#5B6B7A", B2 = "#8290A0", B3 = "#A9B4C0", B4 = "#C9D1DA",
             octo_ca_only = "#6BAED6", octo_lv_only = "#2171B5",
             octo_full = "#0F4D92")
# Pareto frontier: best = low HR & high SR (upper-left)
pp <- dt[order(dt$HR, -dt$SR), ]
keep <- logical(nrow(pp)); best <- -Inf
for (i in seq_len(nrow(pp))) if (pp$SR[i] > best) { keep[i] <- TRUE; best <- pp$SR[i] }
pareto <- pp[keep, ]
lab <- aggregate(cbind(HR, SR) ~ config, dt, mean)
lab$cfg_lbl <- cfg_short[as.character(lab$config)]
# Manual nudges: the five Octo points cluster at low HR, so spread their labels
lab$nx <- 0; lab$ny <- 0.038
lab$nx[lab$config == "octo_ca_only"] <- -0.055; lab$ny[lab$config == "octo_ca_only"] <-  0.042
lab$nx[lab$config == "octo_lv_only"] <-  0.065; lab$ny[lab$config == "octo_lv_only"] <- -0.012
lab$ny[lab$config == "octo_full"]    <- -0.052
lab$nx[lab$config == "B1"] <- 0.015

p_d <- ggplot(dt, aes(x = HR, y = SR)) +
  geom_line(data = pareto, aes(x = HR, y = SR), colour = "grey55",
            linetype = "dashed", linewidth = 0.5) +
  geom_line(aes(group = config), colour = "grey75", linewidth = 0.35) +
  geom_point(aes(fill = config, shape = backend), size = 2.8,
             colour = "white", stroke = 0.5) +
  geom_text_repel(data = lab, aes(x = HR, y = SR, label = cfg_lbl),
            size = 2.1, colour = "grey25", family = "sans", segment.size = 0.2,
            segment.colour = "grey70", min.segment.length = 0, box.padding = 0.45,
            point.padding = 0.3, force = 3, max.overlaps = Inf, seed = 7) +
  scale_shape_manual(values = c("Qwen2.5-72B" = 21, "Llama-3.3-70B BF16" = 22),
                     guide = "none") +
  scale_fill_manual(values = cfg_col, guide = "none") +
  scale_x_continuous(limits = c(0.18, 1.0), breaks = seq(0.2, 1.0, 0.2),
                     minor_breaks = seq(0.2, 1.0, 0.1)) +
  scale_y_continuous(limits = c(0.28, 0.9), breaks = seq(0.3, 0.9, 0.1),
                     minor_breaks = seq(0.3, 0.9, 0.05)) +
  annotate("text", x = 0.20, y = 0.88, label = "↖ better", hjust = 0,
           size = 2.6, colour = "grey45", fontface = "italic") +
  labs(title = "d   HR-SR trade-off  (○ Qwen, □ Llama)",
       x = "Hallucination rate (HR)", y = "Task success rate (SR)") +
  theme_l(legend = FALSE) +
  theme(axis.title.x = element_text(size = 9, face = "bold", margin = margin(t = 3)))

# ---- Compose & export ----------------------------------------------------
fig3 <- (p_a | p_b) / (p_c | p_d) +
  plot_layout(guides = "collect") &
  theme(legend.position = "bottom", legend.title = element_blank(),
        legend.key.size = unit(0.32, "cm"),
        legend.text = element_text(size = 8))

W <- 7.2; H <- 5.6
ggsave(file.path(out_dir, "fig3_baseline_comparison.pdf"), fig3,
       device = cairo_pdf, width = W, height = H, units = "in", bg = "white")
ggsave(file.path(out_dir, "fig3_baseline_comparison.png"), fig3,
       device = "png", width = W, height = H, units = "in", dpi = 300, bg = "white")
cat(sprintf("WROTE fig3_baseline_comparison (%.0f x %.0f px @ 300 DPI)\n", W*300, H*300))
