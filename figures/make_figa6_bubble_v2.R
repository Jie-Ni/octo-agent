#!/usr/bin/env Rscript
# Fig A6 — bubble matrix: per-benchmark HR (colour) and SR (bubble size) in a
# single compact view. REAL values, Qwen-72B & Llama-BF16 on the two executed
# benchmarks (OctoBench-structured, HotpotQA-multihop). ToolBench omitted (not
# executed; old matplotlib version used mock ToolBench data). Llama
# Octo-LV-only = n/a (Table E2). Complements fig5 (which splits HR/SR apart).

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(jsonlite); library(dplyr); library(tidyr)
  library(scales); library(ggsci)
})

metrics_path <- "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/real_metrics_v3.json"
out_dir <- "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/figs_v7_R"
m  <- fromJSON(metrics_path, simplifyVector = FALSE)
pb <- m$per_benchmark

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_short <- c(B1="B1", B2="B2", B3="B3", B4="B4",
               octo_ca_only="O-CA", octo_lv_only="O-LV", octo_full="O-Full")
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
d$row <- paste0(d$backend, " · ",
                ifelse(d$bench == "OctoBench_structured", "OctoBench", "HotpotQA"))
row_levels <- c("Qwen-72B · OctoBench","Qwen-72B · HotpotQA",
                "Llama-BF16 · OctoBench","Llama-BF16 · HotpotQA")
d$row    <- factor(d$row, levels = rev(row_levels))   # first row at top
d$config <- factor(d$config, levels = cfg_order, labels = cfg_short[cfg_order])

pal_hr <- c("#1A9850","#66BD63","#A6D96A","#FEE08B","#F46D43","#D73027")
ok <- d[d$status == "ok", ]
na <- d[d$status == "na", ]

p <- ggplot(ok, aes(x = config, y = row)) +
  geom_point(aes(size = SR, fill = HR), shape = 21, colour = "grey25", stroke = 0.35) +
  { if (nrow(na) > 0) geom_text(data = na, aes(x = config, y = row),
            label = "n/a", size = 2.4, colour = "grey55", family = "sans",
            inherit.aes = FALSE) } +
  scale_size_area(max_size = 11, limits = c(0, 1),
                  breaks = c(0.2, 0.5, 0.8), name = "SR") +
  scale_fill_gradientn(colours = pal_hr, limits = c(0, 1), oob = scales::squish,
                       name = "HR", breaks = seq(0, 1, 0.25),
                       guide = guide_colourbar(barheight = unit(2.6, "cm"),
                                               barwidth = unit(0.32, "cm"),
                                               order = 1)) +
  scale_x_discrete(position = "top") +
  labs(title = "Per-benchmark HR (colour) and SR (bubble size)",
       x = NULL, y = NULL,
       caption = "Bubble area scales with task success rate (larger = higher SR). Colour = hallucination rate (HR): green low, red high. n/a = not judged.") +
  theme_minimal(base_size = 9, base_family = "sans") +
  theme(
    plot.title   = element_text(face = "bold", size = 10, hjust = 0,
                                margin = margin(b = 6)),
    axis.text.x  = element_text(size = 8.5, face = "bold"),
    axis.text.y  = element_text(size = 8.5),
    panel.grid.major = element_line(colour = "grey93", linewidth = 0.3),
    panel.grid.minor = element_blank(),
    legend.position = "right",
    legend.title = element_text(size = 8.5, face = "bold"),
    legend.text  = element_text(size = 7.5),
    plot.caption = element_text(size = 7, hjust = 0, colour = "grey35",
                                margin = margin(t = 6)),
    plot.margin  = margin(6, 8, 4, 6))

W <- 7.4; H <- 3.4
ggsave(file.path(out_dir, "fig_a6_bubble_matrix.pdf"), p,
       device = cairo_pdf, width = W, height = H, units = "in", bg = "white")
ggsave(file.path(out_dir, "fig_a6_bubble_matrix.png"), p,
       device = "png", width = W, height = H, units = "in", dpi = 300, bg = "white")
cat("WROTE fig_a6_bubble_matrix\n")
