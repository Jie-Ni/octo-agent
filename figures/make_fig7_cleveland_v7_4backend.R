#!/usr/bin/env Rscript
# Fig 7 — Cleveland-dot summary, FOUR backends (replaces Codex v6 which only had 2)
# Reads canonical real_metrics_v3.json
# Lancet / ggsci style, consistent with fig6_tau_sensitivity + figs 24-28
# Output: PDF (cairo_pdf) + PNG @ 6.5 x 3.4 in, 300 dpi (1950 x 1020 px)

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork); library(jsonlite)
  library(dplyr); library(tidyr); library(scales)
  library(ggsci)
})
source("nature_style.R")

metrics <- fromJSON(
  "real_metrics_v3.json",
  simplifyVector = FALSE
)
out_dir <- "."
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_label <- c("B1 (Direct)","B2 (CoVe)","B3 (Hier.)","B4 (Debate)",
               "Octo-CA only","Octo-LV only","Octo-Full")
names(cfg_label) <- cfg_order

# Backend selection: Qwen-72B + Llama-BF16 (NOT awq) + Mistral + Qwen-14B
be_keys   <- c("qwen", "llama", "mistral_awq", "qwen_14b")
be_labels <- c("Qwen2.5-72B", "Llama-3.3-70B BF16", "Mistral-Large-2411", "Qwen2.5-14B")

rows <- list()
for (i in seq_along(be_keys)) {
  bk <- be_keys[i]; bl <- be_labels[i]
  for (cfg in cfg_order) {
    v <- metrics$main_table[[bk]][[cfg]]
    if (is.null(v)) {
      rows[[length(rows) + 1]] <- data.frame(
        backend = bl, config = cfg,
        HR = NA_real_, SR = NA_real_, n = 0, status = "not_measured",
        stringsAsFactors = FALSE)
    } else {
      n_val <- if (!is.null(v$n)) v$n else 0
      st <- if (n_val < 100) "low_n" else "ok"
      rows[[length(rows) + 1]] <- data.frame(
        backend = bl, config = cfg,
        HR = if (!is.null(v$HR)) v$HR else NA_real_,
        SR = if (!is.null(v$SR)) v$SR else NA_real_,
        n = n_val, status = st, stringsAsFactors = FALSE)
    }
  }
}
d <- do.call(rbind, rows)

# Compute Δ vs B2 per backend (in pp). B2 (CoVe) is the strongest baseline reference.
b2_hr <- d[d$config == "B2", c("backend", "HR")]
b2_hr <- setNames(b2_hr$HR, b2_hr$backend)
d$DeltaHR <- 100 * (d$HR - b2_hr[d$backend])

# Factor ordering: configs reversed so B1 sits at top of y-axis
d$config_lbl <- factor(d$config, levels = rev(cfg_order),
                       labels = rev(cfg_label[cfg_order]))
d$backend <- factor(d$backend, levels = be_labels)

# Unified Nature backend palette (consistent across every figure)
be_pal <- pal_backend[be_labels]

theme_cleveland <- function(base_size = 9) {
  # Shared Nature theme; add back ONLY a faint vertical guide (dot values read
  # along x), keep y grid off per Nature minimalism.
  theme_nature(base_size) +
    theme(
      axis.title.y = element_blank(),
      panel.grid.major.x = element_line(colour = "#ECECEC", linewidth = 0.3),
      legend.position = "none",
      plot.margin = margin(4, 6, 4, 4)
    )
}

# Highlight band: Octo configurations (bottom 3 rows in display order)
octo_lab <- cfg_label[c("octo_ca_only","octo_lv_only","octo_full")]
octo_idx <- which(levels(d$config_lbl) %in% octo_lab)

make_panel <- function(d_panel, xvar, xlab, ttl, xlim_pad = 0.04) {
  has_data <- !is.na(d_panel[[xvar]]) & d_panel$status != "not_measured"
  x_range <- range(d_panel[[xvar]][has_data], na.rm = TRUE)
  span <- diff(x_range)
  if (span == 0) span <- 1
  xlim <- c(x_range[1] - span * xlim_pad, x_range[2] + span * (xlim_pad + 0.08))

  p <- ggplot(d_panel, aes(x = .data[[xvar]], y = config_lbl, colour = backend))
  # Shade octo rows
  if (length(octo_idx) > 0) {
    p <- p + annotate("rect",
                      ymin = min(octo_idx) - 0.5, ymax = max(octo_idx) + 0.5,
                      xmin = -Inf, xmax = Inf,
                      fill = "#EEF3FA", alpha = 0.6)
  }
  # n.m. annotations for missing rows
  nm <- d_panel[d_panel$status == "not_measured", ]
  if (nrow(nm) > 0) {
    nm$x_nm <- x_range[1] + span * 0.02
    p <- p + geom_text(data = nm, aes(x = x_nm, y = config_lbl),
                       label = "n.m.", colour = "grey55",
                       size = 2.3, family = "sans", inherit.aes = FALSE)
  }
  # low_n footnote marker (e.g., Llama BF16 octo_full n=292)
  ln <- d_panel[d_panel$status == "low_n", ]
  p <- p +
    geom_point(data = subset(d_panel, status == "ok"),
               size = 2.0, alpha = 0.95) +
    scale_colour_manual(values = be_pal, drop = FALSE) +
    scale_x_continuous(limits = xlim, expand = c(0, 0)) +
    labs(title = ttl, x = xlab) +
    theme_cleveland()
  if (nrow(ln) > 0) {
    p <- p + geom_text(data = ln,
                       aes(x = .data[[xvar]], y = config_lbl),
                       label = "*", colour = "grey35",
                       size = 3, nudge_x = span * 0.025,
                       family = "sans", show.legend = FALSE)
  }
  p
}

p_hr <- make_panel(d, "HR", "Hallucination rate", "a   HR")
p_sr <- make_panel(d, "SR", "Task success rate", "b   SR")

# For Δ panel: add reference vertical line at 0
d_delta <- d
d_delta$DeltaHR <- ifelse(is.na(d_delta$HR), NA, d_delta$DeltaHR)
p_d  <- make_panel(d_delta, "DeltaHR", "Δ HR vs B2 (pp)", "c   Δ HR vs B2") +
  geom_vline(xintercept = 0, linetype = "solid", colour = "grey40",
             linewidth = 0.4)

# Combine three panels with ONE shared legend collected at the bottom.
# The colour scales are identical across panels, so patchwork's guides="collect"
# merges them into a single legend. The previous version built a dummy
# ggplot(x=0,y=0)+geom_point(size=3) "legend strip" whose 28 data points were
# NOT hidden by theme_void(), leaving a stray floating dot below panel b.
final <- (p_hr | p_sr | p_d) +
  plot_layout(guides = "collect") &
  theme(legend.position = "bottom",
        legend.title  = element_blank(),
        legend.text   = element_text(size = 8.5),
        legend.key.size = unit(0.4, "cm"),
        legend.margin = margin(t = 2, b = 0))
final <- final & guides(colour = guide_legend(nrow = 1,
                                              override.aes = list(size = 2.8)))

save_fig <- function(name, w, h) {
  pdf_p <- file.path(out_dir, paste0(name, ".pdf"))
  png_p <- file.path(out_dir, paste0(name, ".png"))
  ggsave(pdf_p, final, width = w, height = h, units = "in",
         device = cairo_pdf, bg = "white")
  ggsave(png_p, final, width = w, height = h, units = "in",
         dpi = 300, bg = "white")
  cat(sprintf("[saved] %s (%.0f x %.0f px @ 300 DPI)\n",
              name, w * 300, h * 300))
}

save_fig("fig7_cleveland_v7_4be", w = 6.5, h = 3.4)
cat("DONE\n")
