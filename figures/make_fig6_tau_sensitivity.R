#!/usr/bin/env Rscript
# Fig 6 — tau-sensitivity (Gate 1 fuzzy threshold sweep)
# Lancet / ggsci style, consistent with figs 24-28 (make_figs_v7_nature_v3.R)
# Output: PDF (cairo_pdf) + PNG at 6.0 x 2.7 inches @ 300dpi (1800x810)

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork)
  library(dplyr); library(tidyr); library(scales)
  library(ggsci)
})
source("nature_style.R")

in_csv  <- "tau_sensitivity.csv"
out_dir <- "."
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

d <- read.csv(in_csv, stringsAsFactors = FALSE)
# Filter to octo_* only — B1-B4 have no Gate 1
d <- d[grepl("^octo_", d$config), ]

# Friendly labels
cfg_levels <- c("octo_ca_only", "octo_lv_only", "octo_full")
cfg_labels <- c("Octo-CA", "Octo-LV", "Octo-Full")
d$config <- factor(d$config, levels = cfg_levels, labels = cfg_labels)

be_levels <- c("llama_bf16", "mistral", "qwen14b")
be_labels <- c("Llama-3.3-70B BF16", "Mistral-Large-2411", "Qwen2.5-14B")
d$backend <- factor(d$backend, levels = be_levels, labels = be_labels)

# Unified Nature backend palette (consistent across every figure)
be_pal <- pal_backend[c("Llama-3.3-70B BF16","Mistral-Large-2411","Qwen2.5-14B")]

# Nature theme: shared theme_nature + tau-panel specifics (inside legend, ticks)
theme_lancet_nature <- function(base_size = 9) {
  theme_nature(base_size) +
    theme(
      axis.ticks.length = unit(2.5, "pt"),
      legend.key.size = unit(0.30, "cm"),
      legend.text = element_text(size = base_size - 1.2),
      legend.margin = margin(0, 0, 0, 0))
}

# ---- Panel (a): Octo-Full pass_rate vs tau, line + points per backend ----
d_full <- d[d$config == "Octo-Full", ]
p_a <- ggplot(d_full, aes(x = tau, y = pass_rate,
                          colour = backend, shape = backend, group = backend)) +
  geom_vline(xintercept = 0.80, linetype = "dashed",
             colour = "grey55", linewidth = 0.4) +
  annotate("text", x = 0.80, y = 0.715, label = "runtime",
           hjust = -0.08, size = 2.4, colour = "grey35", family = "sans") +
  geom_line(linewidth = 0.65) +
  geom_point(size = 1.9, stroke = 0.5, fill = "white") +
  scale_colour_manual(values = be_pal) +
  scale_shape_manual(values = c("Llama-3.3-70B BF16" = 16,
                                "Mistral-Large-2411" = 17,
                                "Qwen2.5-14B"        = 15)) +
  scale_x_continuous(breaks = c(0.70, 0.75, 0.80, 0.85, 0.90),
                     limits = c(0.685, 0.915), expand = c(0, 0)) +
  scale_y_continuous(limits = c(0, 0.78), breaks = seq(0, 0.7, 0.1),
                     labels = percent_format(accuracy = 1), expand = c(0, 0)) +
  labs(title = expression(bold("a   ") * "Octo-Full pass-rate vs. " * tau),
       x = expression("Gate 1 fuzzy threshold " * tau),
       y = "Gate 1 pass-rate") +
  theme_lancet_nature()

# ---- Panel (b): faceted view ca_only / lv_only / full, all backends ----
p_b <- ggplot(d, aes(x = tau, y = pass_rate,
                     colour = backend, shape = backend, group = backend)) +
  geom_vline(xintercept = 0.80, linetype = "dashed",
             colour = "grey55", linewidth = 0.4) +
  geom_line(linewidth = 0.55) +
  geom_point(size = 1.5, stroke = 0.4, fill = "white") +
  facet_wrap(~ config, nrow = 1) +
  scale_colour_manual(values = be_pal) +
  scale_shape_manual(values = c("Llama-3.3-70B BF16" = 16,
                                "Mistral-Large-2411" = 17,
                                "Qwen2.5-14B"        = 15)) +
  scale_x_continuous(breaks = c(0.70, 0.80, 0.90),
                     limits = c(0.685, 0.915),
                     expand = expansion(mult = 0.10)) +
  scale_y_continuous(limits = c(0, 0.78), breaks = seq(0, 0.7, 0.2),
                     labels = percent_format(accuracy = 1), expand = c(0, 0)) +
  labs(title = expression(bold("b   ") * "Pass-rate across Octo variants"),
       x = expression("Gate 1 fuzzy threshold " * tau),
       y = "Gate 1 pass-rate") +
  theme_lancet_nature() +
  theme(panel.spacing.x = unit(0.55, "cm")) +
  guides(colour = "none", shape = "none")

fig6 <- p_a + p_b + plot_layout(ncol = 2, widths = c(1, 1.15), guides = "collect") &
  theme(legend.position = "bottom", legend.title = element_blank())

# ---- Export ----
W_IN <- 6.0; H_IN <- 3.05; DPI <- 300
pdf_path <- file.path(out_dir, "fig6_tau_sensitivity.pdf")
png_path <- file.path(out_dir, "fig6_tau_sensitivity.png")

ggsave(pdf_path, fig6, device = cairo_pdf,
       width = W_IN, height = H_IN, units = "in")
ggsave(png_path, fig6, device = "png",
       width = W_IN, height = H_IN, units = "in", dpi = DPI)

cat(sprintf("WROTE %s\nWROTE %s\n", pdf_path, png_path))
