#!/usr/bin/env Rscript
# Judge-robustness figure: the cross-backend Octo-Full HR convergence + the
# per-sample agreement survive a change of judge family (Qwen2.5-72B vs
# Llama-3.3-70B-AWQ). Addresses the "single fixed judge" confound directly.
.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork); library(dplyr); library(tidyr)
})
source("nature_style.R")

d <- read.csv("interjudge_matched.csv", stringsAsFactors = FALSE)
d$qwen_hr  <- as.numeric(d$qwen_hr)
d$llama_hr <- as.numeric(d$llama_hr)
d <- d[!is.na(d$qwen_hr) & !is.na(d$llama_hr), ]

be_lab <- c(qwen = "Qwen-72B", llama = "Llama-AWQ", llama_bf16 = "Llama-BF16",
            mistral_awq = "Mistral", qwen_14b = "Qwen-14B")

# ---- Panel a: Octo-Full HR per backend, two judges ----
of  <- d[d$config == "octo_full", ]
agg <- of %>% group_by(backend) %>%
  summarise(Qwen = mean(qwen_hr), Llama = mean(llama_hr), .groups = "drop")
agg$be <- factor(be_lab[agg$backend], levels = be_lab)
aggl <- pivot_longer(agg, c(Qwen, Llama), names_to = "Judge", values_to = "HR")
aggl$Judge <- factor(aggl$Judge, levels = c("Qwen", "Llama"))
band <- range(aggl$HR)
pa <- ggplot(aggl, aes(x = be, y = HR, colour = Judge, group = Judge)) +
  annotate("rect", xmin = -Inf, xmax = Inf, ymin = band[1], ymax = band[2],
           fill = "#EEF3FA", alpha = 0.8) +
  geom_line(aes(group = Judge), linewidth = 0.45, alpha = 0.45) +
  geom_point(aes(shape = Judge), size = 2.6, fill = "white", stroke = 0.8) +
  scale_colour_manual(values = c(Qwen = "#0F4D92", Llama = "#9A4D8E"),
                      name = "Judge", labels = c("Qwen-72B", "Llama-AWQ")) +
  scale_shape_manual(values = c(Qwen = 16, Llama = 17), name = "Judge",
                     labels = c("Qwen-72B", "Llama-AWQ")) +
  scale_y_continuous(limits = c(0, 0.42), breaks = seq(0, 0.4, 0.1)) +
  labs(title = "a   Octo-Full HR converges under both judge families",
       subtitle = "Switching the judge shifts the level, not the convergence",
       x = NULL, y = "Hallucination rate (HR)") +
  theme_nature(8.5) +
  theme(axis.text.x = element_text(angle = 20, hjust = 1),
        legend.position = c(0.99, 0.99), legend.justification = c(1, 1),
        legend.background = element_rect(fill = alpha("white", 0.9), colour = NA),
        legend.key.size = unit(0.32, "cm"))

# ---- Panel b: per-sample judge agreement, gated vs baseline ----
d$grp <- ifelse(d$config == "octo_full", "Gated (Octo-Full)", "Baseline (B1-B3)")
rg <- cor(d$qwen_hr[d$grp == "Gated (Octo-Full)"], d$llama_hr[d$grp == "Gated (Octo-Full)"])
rb <- cor(d$qwen_hr[d$grp != "Gated (Octo-Full)"], d$llama_hr[d$grp != "Gated (Octo-Full)"])
pb <- ggplot(d, aes(x = qwen_hr, y = llama_hr, colour = grp)) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed",
              colour = "grey60", linewidth = 0.4) +
  geom_jitter(width = 0.035, height = 0.035, alpha = 0.28, size = 0.85) +
  scale_colour_manual(values = c("Gated (Octo-Full)" = "#0F4D92",
                                 "Baseline (B1-B3)" = "#B64342"), name = NULL) +
  annotate("text", x = 0.03, y = 0.98, hjust = 0, vjust = 1, size = 2.6,
           colour = "#0F4D92", fontface = "bold",
           label = sprintf("Gated:  r = %.2f", rg)) +
  annotate("text", x = 0.03, y = 0.88, hjust = 0, vjust = 1, size = 2.6,
           colour = "#B64342", fontface = "bold",
           label = sprintf("Baseline:  r = %.2f", rb)) +
  coord_equal(xlim = c(0, 1), ylim = c(0, 1)) +
  guides(colour = guide_legend(override.aes = list(alpha = 1, size = 2))) +
  labs(title = "b   Per-sample judge agreement",
       subtitle = "Gated output is unambiguous; baselines are judge-dependent",
       x = "Qwen-72B judge HR", y = "Llama-AWQ judge HR") +
  theme_nature(8.5) +
  theme(legend.position = c(0.99, 0.02), legend.justification = c(1, 0),
        legend.background = element_rect(fill = alpha("white", 0.9), colour = NA),
        legend.key.size = unit(0.32, "cm"))

fig <- pa + pb + plot_layout(widths = c(1, 1))
ggsave("fig_judgerobust.pdf", fig, device = cairo_pdf, width = 7.6, height = 3.4, bg = "white")
ggsave("fig_judgerobust.png", fig, device = "png", width = 7.6, height = 3.4, dpi = 300, bg = "white")
cat(sprintf("WROTE fig_judgerobust ; gated r=%.3f baseline r=%.3f\n", rg, rb))
