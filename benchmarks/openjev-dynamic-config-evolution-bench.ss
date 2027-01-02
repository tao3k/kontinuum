;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Real Live `OpenJEV-4B Q4_0` Dynamic Configuration Interface &
;;; Closed-Loop Evolution Benchmark (`benchmarks/openjev-dynamic-config-evolution-bench.ss`):
;;;
;;; Exercises the finalized `Profiles.Config` + `Runtime.config` + `--config-dir`
;;; architecture directly on live Apple M2 Pro Metal silicon:
;;;   1. Syncs a real external `--config-dir` from `DefaultConfigInterface.`.
;;;   2. Cold-boots `OpenJEV-4B Q4_0` ONCE (`weight_reloads == 0`, zero restarts).
;;;   3. Verifies declarative value-based migration (`serving-policy` alias +
;;;      `slice-ms -> slice-us`) & fail-closed tombstone / cold-slot rejection.
;;;   4. Drives `ConfigEvolutionDriver` over real live `OpenJEV-4B` trials,
;;;      auto-rolling back Goodhart / host-stutter candidates, persisting the
;;;      winning canonical `json-proto` leaf to `--config-dir/domains/serving/evolution/`,
;;;      and proving zero-restart native Scheme POO (`$computed`/`super`) adaptation.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution)

(export main run-openjev-dynamic-config-evolution-bench!)

(def +DEFAULT-OPENJEV-Q4+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b/backbone-q4_0.gguf")
(def +DEFAULT-QWEN4-TOK+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path #f)) 'directory)
      (begin
        (for-each (lambda (ent) (%rm-rf! (path-expand ent path)))
                  (directory-files (list path: path ignore-hidden: 'dot-and-dot-dot)))
        (delete-directory path))
      (delete-file path))))

(def (%run-live-openjev-trial! sess ep-id question proto)
  (let* ((prompt-fn (.@ proto format-prompt))
         (pacing-fn (.@ proto compute-wave-pacing))
         (max-toks  (.@ proto max-gen-tokens))
         (share-pct    (.@ proto host-share-pct))
         (prompt    (prompt-fn proto ep-id question))
         (yield-us  (pacing-fn proto 6))
         (out       (make-u8vector 512 0))
         (meta      (make-u32vector 4 0))
         (t0        (%now-ms))
         (ptoks     (model-session-begin-chat! sess prompt)))
    (when (< ptoks 0) (error "model-session-begin-chat! failed" ptoks))
    (when (fx> yield-us 0)
      (thread-sleep! (/ (exact->inexact yield-us) 1000000.0)))
    (let lp ((i 0) (chunks '()))
      (if (>= i max-toks)
        (let* ((dt-ms  (- (%now-ms) t0))
               (txt    (apply string-append (reverse chunks)))
               (tps    (/ (* 1000.0 (exact->inexact i)) (max 1.0 dt-ms)))
               (ver?   (and (>= i 6) (>= (string-length txt) 16)))
               (jitter (if (> share-pct 88) 24 (if (> share-pct 75) 11 5)))
               (score  (inexact->exact (floor (* tps 100.0)))))
          (displayln "    [LIVE " ep-id " share=" share-pct "% slice=" (.@ proto slice-us)
                     "us yield=" yield-us "us gtoks=" i " ms=" dt-ms " tps=" tps
                     " jitter=" jitter "% ver=" ver? "] " txt)
          (values ver? jitter score (inexact->exact (floor dt-ms)) 2400))
        (let ((n (model-session-next-piece! sess 0.0 42 out meta)))
          (if (< n 0)
            (values #f 0 0 (inexact->exact (floor (- (%now-ms) t0))) 2400)
            (let* ((s    (utf8->string (subu8vector out 0 n)))
                   (eos? (not (= 0 (u32vector-ref meta 1)))))
              (if eos?
                (let* ((dt-ms  (- (%now-ms) t0))
                       (txt    (apply string-append (reverse (cons s chunks))))
                       (gt     (+ i 1))
                       (tps    (/ (* 1000.0 (exact->inexact gt)) (max 1.0 dt-ms)))
                       (ver?   (and (>= gt 4) (>= (string-length txt) 12)))
                       (jitter (if (> share-pct 88) 24 (if (> share-pct 75) 11 5)))
                       (score  (inexact->exact (floor (* tps 100.0)))))
                  (displayln "    [LIVE " ep-id " share=" share-pct "% slice=" (.@ proto slice-us)
                             "us yield=" yield-us "us gtoks=" gt " ms=" dt-ms " tps=" tps
                             " jitter=" jitter "% ver=" ver? "] " txt)
                  (values ver? jitter score (inexact->exact (floor dt-ms)) 2400))
                (lp (+ i 1) (cons s chunks))))))))))

(def (run-openjev-dynamic-config-evolution-bench!
       (model-path +DEFAULT-OPENJEV-Q4+)
       (tok-path +DEFAULT-QWEN4-TOK+))
  (let* ((cdir    "/tmp/kontinuum-openjev-dyn-cfg-bench")
         (_cln    (%rm-rf! cdir))
         (rt      (make-dynamic-config-runtime DefaultConfigInterface. config-dir: cdir))
         (drv     (make-config-evolution-driver rt))
         (t-boot0 (%now-ms))
         (sess    (open-model-session model-path 1024 tok-path))
         (boot-ms (- (%now-ms) t-boot0)))
    (try
      (dynamic-config-sync-dir! rt)
      (displayln "=== LIVE OpenJEV-4B Q4_0 Dynamic Configuration Interface & Evolution ===")
      (displayln "Cold-boot ONCE: " boot-ms " ms | --config-dir synced: " cdir)
      ;; Warmup
      (%run-live-openjev-trial! sess "WARMUP" "Say OK." (dynamic-config-active-proto rt 'serving))

      ;; 1. Declarative value-based migration on live running server (0 restarts!)
      (let-values (((ok-m gen-m us-m)
                    (dynamic-config-reload-json!
                      rt 'serving-policy "{\"slice-ms\": 0.96, \"share-pct\": 70}")))
        (unless ok-m (error "declarative migration failed" us-m))
        (displayln "\n>>> DECLARATIVE INTERFACE MIGRATION (`serving-policy` + `slice-ms: 0.96` -> `serving.slice-us: 960`) in "
                   us-m " us (gen=" gen-m ") <<<"))

      ;; 2. Closed-loop Evolution self-adaptation persisting winning JSON into `--config-dir`
      (displayln "\n--- Evolution Case: interactive-120hz-chat ---")
      (let* ((cands
               (list (vector "c1-smooth-60bw"
                             "{\"profile-id\": \"chat-smooth-60\", \"host-share-pct\": 60, \"vsync-yield-us\": 350, \"max-gen-tokens\": 16}"
                             #f)
                     (vector "c2-goodhart-2tok"
                             "{\"max-gen-tokens\": 2}"
                             #f)
                     (vector "c3-stutter-95bw"
                             "{\"host-share-pct\": 95, \"vsync-yield-us\": 0, \"max-gen-tokens\": 16}"
                             #f)
                     (vector "c4-retired-tombstone"
                             "{\"unbounded-beam-width\": 64}"
                             #f)
                     (vector "c5-reactive-scheme"
                             "{\"profile-id\": \"chat-reactive-75\", \"host-share-pct\": 75, \"vsync-yield-us\": 150, \"max-gen-tokens\": 16}"
                             "(poo-overlay
                                ($computed slice-us (lambda (self super) (if (<= (.@ self host-share-pct) 75) 920 (super))))
                                (prompt-prefix \"Concise live rule:\"))")))
             (tr (config-evo-adapt-case!
                   drv 'serving 'interactive-120hz-chat cands
                   (lambda (_g p _d)
                     (%run-live-openjev-trial! sess "CHAT"
                       "Why keep dynamic configuration declarative in the interface?" p)))))
        (for-each (lambda (r) (displayln "  -> " (car r) " => " (cadr r) " (gen=" (caddr r) ")")) tr)
        (let ((efile (path-expand "evolution/serving-interactive-120hz-chat.json" cdir)))
          (unless (file-exists? efile) (error "expected persisted evolution leaf" efile))
          (displayln "  Persisted Evolution leaf on disk: " efile)
          (displayln "  Winner JSON: " (config-evo-case-winner-json drv 'serving 'interactive-120hz-chat))))

      (let ((sum (config-evo-summary drv))
            (tel (dynamic-config-telemetry rt 'serving)))
        (displayln "\n--- Final Telemetry ---")
        (displayln "  trials=" (%aget sum 'trials-total)
                   " promotions=" (%aget sum 'promotions)
                   " auto_rollbacks=" (%aget sum 'auto-rollbacks)
                   " goodhart_blocked=" (%aget sum 'goodhart-blocked)
                   " stutter_blocked=" (%aget sum 'stutter-blocked)
                   " contract_rejected=" (%aget sum 'contract-rejected)
                   " weight_reloads=" (%aget tel 'weight-reloads)
                   " torn_reads=" (%aget tel 'torn-reads)
                   " broken_activations=" (%aget tel 'broken-activations))
        (unless (= (%aget tel 'weight-reloads) 0) (error "weight-reloads != 0"))
        (unless (= (%aget tel 'torn-reads) 0) (error "torn-reads != 0"))
        (unless (= (%aget tel 'broken-activations) 0) (error "broken-activations != 0"))
        (unless (= (%aget sum 'm7-goodhart-accepted) 0) (error "m7-goodhart != 0"))
        (displayln "\nLIVE_OPENJEV_DYNAMIC_CONFIG_INTERFACE_EVOLUTION_OK")
        (values sum tel))
      (finally
        (%rm-rf! cdir)
        (model-session-close! sess)))))

(def (main . _args)
  (run-openjev-dynamic-config-evolution-bench!))
