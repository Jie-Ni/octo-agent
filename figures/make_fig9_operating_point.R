#!/usr/bin/env Rscript
# Fig 9 -- HR-SR operating points, SMALL MULTIPLES faceted by backend.
# Single-panel scatter overlapped because many configs share HR ~0.25-0.32;
# faceting puts each backend's 7 configs in its own uncrowded panel. x = HR
# (reversed: lower = right = better), y = SR, bubble size = latency (x B1, log),
# fill separates baselines from gated Octo configs. REAL values, real_metrics_v3.json.
# Mistral-Large omitted (released SR/latency grid not reconciled; cross-family HR
# is in the convergence figure). Integrity: Llama-BF16 Octo-LV n/a -> dropped;
# Qwen-14B Octo-LV (HR 0, SR 0) is a real abstention-floor collapse -> kept.

suppressPackageStartupMessages({
  library(ggplot2); library(jsonlite); library(dplyr); library(scales); library(ggrepel)
})
source("nature_style.R")

m  <- fromJSON("real_metrics_v3.json", simplifyVector = FALSE)
mt <- m$main_table
cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_short <- c(B1="B1", B2="B2", B3="B3", B4="B4",
               octo_ca_only="CA", octo_lv_only="LV", octo_full="Full")
be_keys <- c("qwen","llama","llama_awq","qwen_14b")
be_lab  <- c(qwen="Qwen2.5-72B", llama="Llama-3.3-70B BF16",
             llama_awq="Llama-3.3-70B AWQ", qwen_14b="Qwen2.5-14B")

rows <- list()
for (bk in be_keys) for (cfg in cfg_order) {
  v <- mt[[bk]][[cfg]]
  if (is.null(v)) next
  # (Llama-BF16 Octo-LV-only now judged: job 54503 -> point shown)
  rows[[length(rows)+1]] <- data.frame(
    backend = unname(be_lab[bk]), cshort = unname(cfg_short[cfg]),
    HR = if (!is.null(v$HR)) v$HR else NA_real_,
    SR = if (!is.null(v$SR)) v$SR else NA_real_,
    Lat = if (!is.null(v$Lat_x_B1)) v$Lat_x_B1 else NA_real_,
    grp = if (grepl("octo", cfg)) "Octo (gated)" else "Baseline",
    stringsAsFactors = FALSE)
}
d <- do.call(rbind, rows)
d <- d[!is.na(d$HR) & !is.na(d$SR) & !is.na(d$Lat), ]
d$backend <- factor(d$backend, levels = unname(be_lab))
d$grp <- factor(d$grp, levels = c("Baseline","Octo (gated)"))

grp_pal <- pal_grp  # Nature: neutral baselines, hero-blue Octo

p <- ggplot(d, aes(x = HR, y = SR)) +
  # faint cue: the ideal corner (low HR, high SR) — empty, which is the trade-off
  annotate("text", x = 0.06, y = 0.97, label = "ideal", hjust = 0, vjust = 1,
           size = 2.5, fontface = "italic", colour = "#B4B4B4") +
  geom_point(aes(fill = grp, size = Lat), shape = 21, colour = "white",
             stroke = 0.55, alpha = 0.92) +
  geom_text_repel(aes(label = cshort), size = 2.05, colour = nat_greyd,
                  segment.size = 0.18, segment.colour = "grey70", min.segment.length = 0,
                  box.padding = 0.34, point.padding = 0.3, force = 2.5,
                  max.overlaps = Inf, seed = 7) +
  facet_wrap(~ backend, nrow = 2) +
  scale_x_reverse(limits = c(1.0, -0.02), breaks = seq(0, 1, 0.25),
                  minor_breaks = NULL) +
  scale_y_continuous(limits = c(-0.02, 1.0), breaks = seq(0, 1, 0.25),
                     minor_breaks = NULL) +
  scale_fill_manual(values = grp_pal, name = NULL,
                    guide = guide_legend(override.aes = list(size = 3.4))) +
  scale_size(range = c(2.2, 8.5), trans = "log10", breaks = c(1, 10, 50, 200),
             name = expression(Latency~(""%*%"B1, log"))) +
  labs(title = "HR–SR operating points, faceted by backend",
       subtitle = "Baselines (grey): high success, high hallucination.  Gated Octo (blue): low hallucination, lower success, higher latency (bubble size).",
       x = "Hallucination rate (HR)  —  lower is better →",
       y = "Task success rate (SR)") +
  theme_nature(8.5) +
  theme(panel.spacing = unit(0.55, "cm"),
        legend.box = "vertical", legend.key.size = unit(0.42, "cm"))

W <- 8.2; H <- 5.6
ggsave("fig9_operating_point.pdf", p, device = cairo_pdf, width = W, height = H, units = "in", bg = "white")
ggsave("fig9_operating_point.png", p, device = "png", width = W, height = H, units = "in", dpi = 300, bg = "white")
cat("WROTE fig9 (faceted) ; backends =", length(unique(d$backend)), "; points =", nrow(d), "\n")
