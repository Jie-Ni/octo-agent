#!/usr/bin/env Rscript
# Fig 5 (per-benchmark) — REAL per-benchmark HR & SR heatmaps.
# Qwen-72B & Llama-BF16 on the TWO executed benchmarks (OctoBench-structured,
# HotpotQA-multihop). ToolBench-tool was NOT executed (future work, Sec 6.5);
# the OLD matplotlib version painted MOCK ToolBench columns, directly
# contradicting Tables E1/E2 — those columns are omitted here.
# Llama Octo-LV-only was not judged -> n/a (matches Table E2).

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork); library(jsonlite)
  library(dplyr); library(tidyr); library(scales); library(ggsci)
})

metrics_path <- "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/real_metrics_v3.json"
out_dir <- "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/figs_v7_R"
m  <- fromJSON(metrics_path, simplifyVector = FALSE)
pb <- m$per_benchmark

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_short <- c(B1="B1", B2="B2", B3="B3", B4="B4",
               octo_ca_only="Octo-CA", octo_lv_only="Octo-LV", octo_full="Octo-Full")
bench_keys <- c("OctoBench_structured","HotpotQA_multi")
be_keys <- c("qwen","llama")
be_lab  <- c(qwen="Qwen-72B", llama="Llama-BF16")

rows <- list()
for (bk in be_keys) for (bm in bench_keys) for (cfg in cfg_order) {
  v <- pb[[bk]][[bm]][[cfg]]
  na_force <- FALSE   # Llama-BF16 Octo-LV-only now judged (job 54503)
  if (is.null(v) || na_force) {
    rows[[length(rows)+1]] <- data.frame(
      backend = unname(be_lab[bk]), bench = bm, config = cfg,
      HR = NA_real_, SR = NA_real_, status = "na", stringsAsFactors = FALSE)
  } else {
    rows[[length(rows)+1]] <- data.frame(
      backend = unname(be_lab[bk]), bench = bm, config = cfg,
      HR = if (!is.null(v$HR)) v$HR else NA_real_,
      SR = if (!is.null(v$SR)) v$SR else NA_real_,
      status = "ok", stringsAsFactors = FALSE)
  }
}
d <- do.call(rbind, rows)
d$bcol <- paste0(d$backend, "\n",
                 ifelse(d$bench == "OctoBench_structured", "OctoBench", "HotpotQA"))
col_levels <- c("Qwen-72B\nOctoBench","Qwen-72B\nHotpotQA",
                "Llama-BF16\nOctoBench","Llama-BF16\nHotpotQA")
d$bcol   <- factor(d$bcol, levels = col_levels)
d$config <- factor(d$config, levels = rev(cfg_order),
                   labels = rev(cfg_short[cfg_order]))

mk_lbl <- function(val, status) ifelse(status == "na", "n/a", sprintf("%.2f", val))

heat <- function(metric, pal, lim, ttl) {
  ds <- d
  ds$val <- ds[[metric]]
  ds$lbl <- mk_lbl(ds$val, ds$status)
  norm <- (ds$val - lim[1]) / (lim[2] - lim[1])
  ds$tcol <- ifelse(!is.na(ds$val) & (norm > 0.62 | norm < 0.16), "white", "grey12")
  ds$tcol[ds$status == "na"] <- "grey45"
  ggplot(ds, aes(x = bcol, y = config, fill = val)) +
    geom_tile(colour = "white", linewidth = 0.8) +
    geom_text(aes(label = lbl, colour = tcol), size = 2.55, family = "sans",
              show.legend = FALSE) +
    scale_colour_identity() +
    scale_fill_gradientn(colours = pal, limits = lim, oob = scales::squish,
                         na.value = "grey88", name = metric,
                         guide = guide_colourbar(barheight = unit(2.4, "cm"),
                                                 barwidth = unit(0.30, "cm"))) +
    labs(title = ttl, x = NULL, y = NULL) +
    theme_minimal(base_size = 9, base_family = "sans") +
    theme(
      plot.title  = element_text(face = "bold", size = 9.5, hjust = 0,
                                 margin = margin(b = 4)),
      axis.text.x = element_text(size = 6.6, lineheight = 0.85),
      axis.text.y = element_text(size = 8),
      panel.grid  = element_blank(),
      legend.title = element_text(size = 8.5),
      legend.text  = element_text(size = 7),
      plot.margin  = margin(4, 6, 4, 4))
}

# HR: low = green (good)  ->  high = red (bad)
pal_hr <- c("#1A9850","#66BD63","#A6D96A","#FEE08B","#F46D43","#D73027")
# SR: low = pale  ->  high = green (good)
pal_sr <- c("#FFFFE5","#D9F0A3","#78C679","#41AB5D","#238443","#005A32")

p_hr <- heat("HR", pal_hr, c(0, 1), "a   Per-benchmark HR  (green = low = good)")
p_sr <- heat("SR", pal_sr, c(0, 1), "b   Per-benchmark SR  (green = high = good)")

fig5 <- p_hr + p_sr + plot_layout(ncol = 2)

W <- 8.0; H <- 3.7
ggsave(file.path(out_dir, "fig5_perbench_heatmap.pdf"), fig5,
       device = cairo_pdf, width = W, height = H, units = "in", bg = "white")
ggsave(file.path(out_dir, "fig5_perbench_heatmap.png"), fig5,
       device = "png", width = W, height = H, units = "in", dpi = 300, bg = "white")
cat("WROTE fig5_perbench_heatmap\n")
