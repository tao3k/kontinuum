;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End External Weaver & Marlin Three-Horizon Open-Tuning, Four-Family
;;; Operator Wave & Three-Tier EMMU Residency Integration Fixture
;;; (`scenarios/weaver-marlin-open-tuning/objects.ss`).
;;;
;;; Drives Kontinuum strictly from the outside over its open JSON / HTTP/1.1 + SSE
;;; protocol (`POST /v1/tile-crucible/measure-wave`, `/v1/tile-crucible/verify-boundary`,
;;; `/v1/tile-crucible/adapt`, and loopback TCP `start-tile-crucible-http-server!`),
;;; keeping ZERO external LLM orchestrator state inside Kontinuum:
;;;   1. Phase A — Four-Family Real-Data Wave & Three-Tier EMMU Residency Suite:
;;;      Profiles `decode-shortlist`, `sparse-moe-gate-up-down`, `recurrent-gdn-cow`,
;;;      and `attention-super-prune` + `compare_all_tiers: #t` (`warm-uma -> hot-gpu`,
;;;      `cold-bitplane -> hot-gpu`, `packstore -> warm-uma`), verifying `nan_inf_words == 0`,
;;;      `cow_parent_intact == #t`, `all_silent_blocked == #t`, and `all_digest_parity == #t`.
;;;   2. Phase B — External Weaver Horizon 1/2 (Epoch 1 -> Epoch 2):
;;;      Verifies HTTP `422` rejection on Megakernel SRAM overflow, `|Delta ln Z| > 0.02`
;;;      reward hacking, destructive `CoW x CoW` register fusion, and silent
;;;      `cold-bitplane -> hot-gpu` access; pins an active online `<think>` + tool turn
;;;      on Epoch 1, stages `epistemic-super-attention` (`super32-interval-cumulant`)
;;;      with zero mid-turn tears, and promotes atomically to Epoch 2 on turn close.
;;;   3. Phase C — External Weaver Stateful CoW GDN Promotion (Epoch 2 -> Epoch 3):
;;;      Verifies L1 Formal FunFlow CAS `0ms` skip, pins a second concurrent turn on
;;;      Epoch 2, stages `recurrent-gdn-cow-state` (`wy-lemma-cut`, `cow_ulp_diff = 0`),
;;;      and promotes atomically to Epoch 3 on turn close.
;;;   4. Phase D — External Marlin Loopback TCP `127.0.0.1:0` (Epoch 3 -> Epoch 4):
;;;      Verifies HTTP `422` rejection on revoked Marlin peer grant and HTTP `409`
;;;      optimistic Epoch-CAS rejection on stale `expected_base_gen`, then commits
;;;      multi-tier `fused-sparse-moe-gate-up` (`emmu/zero-copy-uma-map` +
;;;      `emmu/stream-bitplane-unpack` + `emmu/async-mmap-page-in`) + authorized
;;;      Marlin interior KV donors (`384` rows) + disjoint `M-Cone` (`4 x 8 = 32` rows)
;;;      over real loopback TCP HTTP/1.1 to Epoch 4!

(import :std/encoding/json
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving
        "types.ss")

(export
  WeaverMarlinFixtureReportContract
  run-weaver-marlin-open-tuning-fixture!
  weaver-marlin-fixture-report->hash
  weaver-marlin-fixture-report->json)

(def %fix-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%json-decode (s : :string))
  (string->json s %fix-json-opts))

(def (%tcp-http-post-json! (port : :fixnum) (path : :string) payload-ht)
  (let* ((body-s (json->string payload-ht))
         (body-b (string->bytes body-s))
         (req-s  (string-append
                   "POST " path " HTTP/1.1\r\n"
                   "Host: 127.0.0.1:" (number->string port) "\r\n"
                   "Content-Type: application/json\r\n"
                   "Content-Length: " (number->string (u8vector-length body-b)) "\r\n"
                   "Connection: close\r\n\r\n"))
         (req-b  (string->bytes req-s))
         (sock   (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (dynamic-wind
      void
      (lambda ()
        (write-subu8vector req-b 0 (u8vector-length req-b) sock)
        (write-subu8vector body-b 0 (u8vector-length body-b) sock)
        (force-output sock)
        (let* ((status-ln (read-line sock))
               (code      (let ((sp1 (let lp ((i 0) (n (string-length status-ln)))
                                       (cond ((fx>= i n) #f)
                                             ((char=? (string-ref status-ln i) #\space) i)
                                             (else (lp (fx+ i 1) n))))))
                            (or (and sp1 (string->number (substring status-ln (fx+ sp1 1) (fx+ sp1 4))))
                                500))))
          (let hdr-lp ()
            (let ((ln (read-line sock)))
              (when (and (string? ln) (> (string-length ln) 0) (not (string=? ln "\r")))
                (hdr-lp))))
          (let ((raw-body (read-line sock #f)))
            (values code (if (string? raw-body) (%json-decode raw-body) (hash))))))
      (lambda ()
        (with-catch void (lambda () (close-port sock)))))))

(def (%clean-distortion-ht)
  (hash ("batch_ulp_diff" 0) ("cow_ulp_diff" 0)
        ("ln_z_drift_milli" 7) ("risk_milli_nats" 62)
        ("ttft_regression_bps" 10020) ("vsync_slice_us" 1220)
        ("inflight_cmdbufs" 2) ("host_jitter_pct" 5)))

(def (%edge-ht (mode : :string) (ptier : :string) (ctier : :string)
               (mig : :string) (stat : :string) (pcow? : :boolean) (ccow? : :boolean)
               (sram : :fixnum) (raw-b : :fixnum) (proj-b : :fixnum))
  (hash ("sync_mode" mode) ("prod_tier" ptier) ("cons_tier" ctier)
        ("residency_migration" mig) ("sufficient_stat" stat)
        ("prod_cow" pcow?) ("cons_cow" ccow?)
        ("combined_sram_bytes" sram) ("combined_icache_ops" 28)
        ("raw_bytes" raw-b) ("projected_bytes" proj-b)
        ("epistemic_min_bytes" proj-b) ("preserved_epistemic_bytes" proj-b)
        ("num_tiles" 8) ("per_tile_us" 4.2) ("sm_contention_us" 0.0)))

(def (%measure-preset-http! coord (act-mode : :string) (preset-nm : :string))
  (let-values (((code _ct body)
                (dispatch-tile-crucible-http-route
                  "POST" "/v1/tile-crucible/measure-wave"
                  (json->string (hash ("wave_preset" preset-nm)
                                      ("actuator_mode" act-mode)
                                      ("warmup_iters" 0)
                                      ("timed_iters" 2)))
                  coordinator: coord)))
    (unless (fx= code 200)
      (error "WeaverMarlinFixture measure-wave failed" preset-nm code body))
    (%json-decode body)))

(def (%extract-mode-ht (mw-ht :~ hash-table?) (mode-str : :string))
  (let lp ((xs (hash-get mw-ht "mode_receipts")))
    (cond ((null? xs) #f)
          ((string=? (hash-get (car xs) "sync_mode") mode-str) (car xs))
          (else (lp (cdr xs))))))

(def (%sum-wave-stats (mw-hts : :list))
  (let outer ((ws mw-hts) (up 0) (nz 0) (bad 0) (cow-ok? #t))
    (if (null? ws)
      (values up nz bad cow-ok?)
      (let inner ((rs (hash-get (car ws) "mode_receipts")) (u up) (z nz) (b bad) (c cow-ok?))
        (if (null? rs)
          (outer (cdr ws) u z b c)
          (let ((r (car rs)))
            (inner (cdr rs)
                   (+ u (hash-ref r "uploaded_bytes" 0))
                   (+ z (hash-ref r "nonzero_output_words" 0))
                   (+ b (hash-ref r "nan_inf_words" 0))
                   (and c (hash-ref r "cow_parent_intact" #t)))))))))

(def (run-weaver-marlin-open-tuning-fixture!
       actuator-mode:     (act-mode "mock")
       use-loopback-tcp?: (use-tcp? #t))
  (let* ((base-mach (load-machine-profile 'macos-apple-pro))
         (coord     (make-quiescent-catalog-coordinator
                      initial-machine:       base-mach
                      publish-process-wide?: #f))
         (ep0       (.@ (quiescent-coord-active-snapshot coord) epoch-id))
         ;; Phase A: Profile all 4 core operator-wave presets + full 3-tier EMMU residency suite
         (mw-dec    (%measure-preset-http! coord act-mode "decode-shortlist"))
         (mw-moe    (%measure-preset-http! coord act-mode "sparse-moe-gate-up-down"))
         (mw-gdn    (%measure-preset-http! coord act-mode "recurrent-gdn-cow"))
         (mw-sup    (%measure-preset-http! coord act-mode "attention-super-prune")))
    (let-values (((xt-code _xt-ct xt-body)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/measure-wave"
                    (json->string (hash ("compare_all_tiers" #t)
                                        ("actuator_mode" act-mode)
                                        ("warmup_iters" 0)
                                        ("timed_iters" 2)))
                    coordinator: coord))
                 ((sum-up-b sum-nz-w sum-bad-w cow-all-ok?)
                  (%sum-wave-stats (list mw-dec mw-moe mw-gdn mw-sup))))
      (unless (fx= xt-code 200)
        (error "WeaverMarlinFixture compare_all_tiers failed" xt-code xt-body))
      (let* ((xt-ht         (%json-decode xt-body))
             (win-mode-sym  (string->symbol (hash-get mw-dec "winner_sync_mode")))
             (drain-us      (exact->inexact (hash-get mw-dec "drain_baseline_us")))
             (win-us        (exact->inexact (hash-get mw-dec "winner_wave_us")))
             (spd-vs-drain  (exact->inexact (hash-get mw-dec "speedup_vs_drain")))
             (moe-lamp-us   (exact->inexact (hash-get (%extract-mode-ht mw-moe "tile-lamport-overlap") "measured_wave_us")))
             (gdn-lamp-us   (exact->inexact (hash-get (%extract-mode-ht mw-gdn "tile-lamport-overlap") "measured_wave_us")))
             (sup-lamp-us   (exact->inexact (hash-get (%extract-mode-ht mw-sup "tile-lamport-overlap") "measured_wave_us")))
             (xt-cnt        (hash-get xt-ht "transition_count"))
             (xt-silent-ok? (and (hash-get xt-ht "all_silent_blocked") #t))
             (xt-parity-ok? (and (hash-get xt-ht "all_digest_parity") #t))
             (xt-saved-b    (hash-get xt-ht "total_staging_bytes_saved"))
             ;; Phase B: Adversarial HTTP 422 probes (Megakernel SRAM, lnZ drift, CoW-x-CoW, silent cross-tier)
             (bad-mega      (%edge-ht "fused-in-register" "hot-gpu" "hot-gpu"
                                      "no-migration-needed" "zero-bit-elided" #f #f 49152 32768 0))
             (bad-cow       (%edge-ht "fused-in-register" "hot-gpu" "hot-gpu"
                                      "no-migration-needed" "zero-bit-elided" #t #t 12288 2048 0))
             (bad-silent    (%edge-ht "tile-lamport-overlap" "cold-bitplane" "hot-gpu"
                                      "no-migration-needed" "super32-interval-cumulant" #t #f 20480 16384 4096))
             (good-sup-edge (%edge-ht "tile-lamport-overlap" "hot-gpu" "hot-gpu"
                                      "no-migration-needed" "super32-interval-cumulant" #t #f 23168 8192 2048))
             (bad-lnz-dist  (let ((d (hash-copy (%clean-distortion-ht))))
                              (hash-put! d "ln_z_drift_milli" 28) d)))
        (let-values (((c-mega _t1 _b1)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string (hash ("schema" "dsl/wave-boundary-spec")
                                            ("boundary_edges" (list bad-mega))
                                            ("distortion_envelope" (%clean-distortion-ht))))
                        coordinator: coord))
                     ((c-lnz _t2 _b2)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string (hash ("schema" "dsl/wave-boundary-spec")
                                            ("boundary_edges" (list good-sup-edge))
                                            ("distortion_envelope" bad-lnz-dist)))
                        coordinator: coord))
                     ((c-cow _t3 _b3)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string (hash ("schema" "dsl/wave-boundary-spec")
                                            ("boundary_edges" (list bad-cow))
                                            ("distortion_envelope" (%clean-distortion-ht))))
                        coordinator: coord))
                     ((c-sil _t4 _b4)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/verify-boundary"
                        (json->string (hash ("schema" "dsl/wave-boundary-spec")
                                            ("boundary_edges" (list bad-silent))
                                            ("distortion_envelope" (%clean-distortion-ht))))
                        coordinator: coord)))
          ;; Epoch 1 -> Epoch 2: Mid-turn staged Super32 Epistemic Attention promotion
          (let* ((pinned-1     (quiescent-coord-open-turn! coord))
                 (_tool-1      (quiescent-coord-stage-tool! coord 1))
                 (gen-1        (hash-get (server-quiescent-crucible-telemetry-hash coord) "active_fence_gen"))
                 (weaver-wb    (hash ("schema" "dsl/wave-boundary-spec")
                                     ("boundary_edges" (list good-sup-edge))
                                     ("distortion_envelope" (%clean-distortion-ht)))))
            (let-values (((cw-code _cw-ct cw-body)
                          (dispatch-tile-crucible-http-route
                            "POST" "/v1/tile-crucible/adapt"
                            (json->string (hash ("preset" "epistemic-super-attention")
                                                ("actuator_mode" act-mode)
                                                ("warmup_iters" 0) ("timed_iters" 1)
                                                ("expected_base_gen" gen-1)
                                                ("wave_boundary_spec" weaver-wb)))
                            coordinator: coord)))
              (unless (fx= cw-code 200)
                (error "WeaverMarlinFixture Phase-B Weaver adapt failed" cw-code cw-body))
              (let* ((cw-ht        (%json-decode cw-body))
                     (staged-mid?  (string=? (hash-get cw-ht "outcome") "staged-for-quiescent-boundary"))
                     (zero-tear-1? (eq? (quiescent-coord-active-machine coord) (.@ pinned-1 machine-profile)))
                     (_cth-1       (quiescent-coord-close-think! coord))
                     (snap-2       (quiescent-coord-close-turn! coord))
                     (ep-2         (.@ snap-2 epoch-id))
                     (gen-2        (hash-get (server-quiescent-crucible-telemetry-hash coord) "active_fence_gen")))
                ;; Phase C: Formal L1 CAS skip + Epoch 2 -> Epoch 3 CoW GDN promotion
                (reset-tile-formal-l1-cache!)
                (let* ((cas-unit    (.o (:: @ TileGeometryFormalUnit.)
                                        tool-ver-ovr: "Lean-4.36-fixture"
                                        runner-fn: (lambda (_u) #t)))
                       (fg-cold     (evaluate-formal-funflow-gate! (list cas-unit) policy: 'cas-skip-unchanged))
                       (fg-warm     (evaluate-formal-funflow-gate! (list cas-unit) policy: 'cas-skip-unchanged))
                       (l1-skip-ok? (and (.@ fg-cold admitted?) (.@ fg-warm admitted?)
                                         (fx= (.@ fg-warm l1-hits) 1) (fx= (.@ fg-warm executed-count) 0)))
                       (pinned-2    (quiescent-coord-open-turn! coord))
                       (gdn-wb      (hash ("schema" "dsl/wave-boundary-spec")
                                          ("boundary_edges"
                                           (list (%edge-ht "tile-lamport-overlap" "hot-gpu" "hot-gpu"
                                                           "no-migration-needed" "wy-lemma-cut" #t #t 12288 512 128)))
                                          ("distortion_envelope" (%clean-distortion-ht)))))
                  (let-values (((cg-code _cg-ct cg-body)
                                (dispatch-tile-crucible-http-route
                                  "POST" "/v1/tile-crucible/adapt"
                                  (json->string (hash ("preset" "recurrent-gdn-cow-state")
                                                      ("actuator_mode" act-mode)
                                                      ("warmup_iters" 0) ("timed_iters" 1)
                                                      ("expected_base_gen" gen-2)
                                                      ("wave_boundary_spec" gdn-wb)))
                                  coordinator: coord)))
                    (unless (fx= cg-code 200)
                      (error "WeaverMarlinFixture Phase-C CoW GDN adapt failed" cg-code cg-body))
                    (let* ((cg-ht        (%json-decode cg-body))
                           (staged-2?    (string=? (hash-get cg-ht "outcome") "staged-for-quiescent-boundary"))
                           (zero-tear-2? (eq? (quiescent-coord-active-machine coord) (.@ pinned-2 machine-profile)))
                           (_cth-2       (quiescent-coord-close-think! coord))
                           (snap-3       (quiescent-coord-close-turn! coord))
                           (ep-3         (.@ snap-3 epoch-id))
                           (gen-3        (hash-get (server-quiescent-crucible-telemetry-hash coord) "active_fence_gen"))
                           ;; Phase D: Multi-Tier EMMU + Marlin Donor Commit over Loopback TCP (Epoch 3 -> Epoch 4)
                           (multi-edges  (list (%edge-ht "tile-lamport-overlap" "warm-uma" "hot-gpu"
                                                         "emmu/zero-copy-uma-map" "sparse-u32-index-map" #f #f 24576 65536 8192)
                                               (%edge-ht "tile-lamport-overlap" "cold-bitplane" "hot-gpu"
                                                         "emmu/stream-bitplane-unpack" "super32-interval-cumulant" #t #f 23168 16384 4096)
                                               (%edge-ht "tile-lamport-overlap" "packstore" "warm-uma"
                                                         "emmu/async-mmap-page-in" "sparse-u32-index-map" #f #f 20480 32768 8192)))
                           (revoked-ep   (hash ("schema" "dsl/epistemic-cut-envelope")
                                               ("marlin_cut_matched" #t) ("marlin_grant_active" #f)
                                               ("donor_rows_adopted" 384) ("m_cone_parallel_holes" 4)
                                               ("m_cone_overlap_count" 0) ("gqa_fold_ratio" 8)
                                               ("verified_entropy_bits" 384.0) ("elapsed_ms" 1.8)
                                               ("nsr_zero_dram_pct" 92.0) ("l3_ecm_wakeups" 1)))
                           (valid-ep     (let ((e (hash-copy revoked-ep)))
                                           (hash-put! e "marlin_grant_active" #t) e))
                           (valid-wb4    (hash ("schema" "dsl/wave-boundary-spec")
                                               ("boundary_edges" multi-edges)
                                               ("distortion_envelope" (%clean-distortion-ht))
                                               ("epistemic_envelope" valid-ep))))
                      (let-values (((c-rev _t5 _b5)
                                    (dispatch-tile-crucible-http-route
                                      "POST" "/v1/tile-crucible/verify-boundary"
                                      (json->string (hash ("schema" "dsl/wave-boundary-spec")
                                                          ("boundary_edges" multi-edges)
                                                          ("distortion_envelope" (%clean-distortion-ht))
                                                          ("epistemic_envelope" revoked-ep)))
                                      coordinator: coord))
                                   ((c-stale _t6 _b6)
                                    (dispatch-tile-crucible-http-route
                                      "POST" "/v1/tile-crucible/stage-machine"
                                      (json->string (hash ("artifact_digest" "sha256:stale-worker-attempt")
                                                          ("expected_base_gen" gen-1)))
                                      coordinator: coord)))
                        (let ((marlin-req (hash ("preset" "fused-sparse-moe-gate-up")
                                                ("actuator_mode" act-mode)
                                                ("warmup_iters" 0) ("timed_iters" 1)
                                                ("expected_base_gen" gen-3)
                                                ("wave_boundary_spec" valid-wb4))))
                          (let-values (((cm-code cm-ht tcp-ok?)
                                        (if use-tcp?
                                          (let ((srv (start-tile-crucible-http-server! port: 0 coordinator: coord)))
                                            (dynamic-wind
                                              void
                                              (lambda ()
                                                (let-values (((sc sht)
                                                              (%tcp-http-post-json!
                                                                (tile-crucible-http-server-port srv)
                                                                "/v1/tile-crucible/adapt"
                                                                marlin-req)))
                                                  (values sc sht (fx= sc 200))))
                                              (lambda () (stop-tile-crucible-http-server! srv))))
                                          (let-values (((sc _sct sb)
                                                        (dispatch-tile-crucible-http-route
                                                          "POST" "/v1/tile-crucible/adapt"
                                                          (json->string marlin-req)
                                                          coordinator: coord)))
                                            (values sc (%json-decode sb) (fx= sc 200))))))
                            (unless (fx= cm-code 200)
                              (error "WeaverMarlinFixture Phase-D Marlin adapt failed" cm-code cm-ht))
                            (let* ((fb4          (hash-get cm-ht "llm_feedback"))
                                   (eled4        (hash-get fb4 "epistemic_ledger"))
                                   (tel4         (quiescent-coord-telemetry coord))
                                   (ep-4         (.@ tel4 active-epoch-id))
                                   (donors       (hash-get eled4 "interior_donor_hit_rows"))
                                   (mcone        (hash-get eled4 "m_cone_effective_rows"))
                                   (mega-422?    (fx= c-mega 422))
                                   (lnz-422?     (fx= c-lnz 422))
                                   (cow-422?     (fx= c-cow 422))
                                   (sil-422?     (fx= c-sil 422))
                                   (rev-422?     (fx= c-rev 422))
                                   (stale-409?   (fx= c-stale 409))
                                   (mid-ok?      (and staged-mid? staged-2?))
                                   (zero-tear?   (and zero-tear-1? zero-tear-2?))
                                   (all-ok?      (and (> sum-up-b 0) (> sum-nz-w 0) (fx= sum-bad-w 0)
                                                      cow-all-ok? (fx= xt-cnt 3) xt-silent-ok? xt-parity-ok?
                                                      (> xt-saved-b 300000)
                                                      mega-422? lnz-422? cow-422? sil-422? rev-422? stale-409?
                                                      mid-ok? zero-tear? l1-skip-ok? tcp-ok?
                                                      (fx> ep-2 ep0) (fx> ep-3 ep-2) (fx> ep-4 ep-3)
                                                      (fx= (.@ tel4 weight-reloads) 0)
                                                      (fx= (.@ tel4 torn-reads) 0))))
                              (.o ok?:                                 all-ok?
                                  wave-winner-mode:                    win-mode-sym
                                  drain-baseline-us:                   drain-us
                                  winner-wave-us:                      win-us
                                  speedup-vs-drain:                    spd-vs-drain
                                  sparse-moe-lamport-us:               moe-lamp-us
                                  gdn-cow-lamport-us:                  gdn-lamp-us
                                  super-attn-lamport-us:               sup-lamp-us
                                  cow-parent-states-intact?:           cow-all-ok?
                                  cross-tier-transitions-verified:     xt-cnt
                                  cross-tier-all-silent-blocked?:      xt-silent-ok?
                                  cross-tier-all-digest-parity?:       xt-parity-ok?
                                  cross-tier-staging-bytes-saved:      xt-saved-b
                                  real-uploaded-bytes:                 sum-up-b
                                  output-nonzero-words:                sum-nz-w
                                  output-nan-inf-words:                sum-bad-w
                                  megakernel-422-blocked?:             mega-422?
                                  reward-hack-422-blocked?:            lnz-422?
                                  cow-destructive-fusion-422-blocked?: cow-422?
                                  silent-cross-tier-422-blocked?:      sil-422?
                                  revoked-marlin-422-blocked?:         rev-422?
                                  stale-cas-409-blocked?:              stale-409?
                                  mid-turn-staged?:                    mid-ok?
                                  mid-turn-zero-tears?:                zero-tear?
                                  formal-l1-cas-skip?:                 l1-skip-ok?
                                  tcp-wire-roundtrip-ok?:              tcp-ok?
                                  initial-epoch:                       ep0
                                  epoch-after-weaver:                  ep-2
                                  epoch-after-cow-gdn:                 ep-3
                                  epoch-after-marlin:                  ep-4
                                  final-donor-rows:                    donors
                                  final-m-cone-rows:                   mcone
                                  weight-reloads:                      (.@ tel4 weight-reloads)
                                  torn-reads:                          (.@ tel4 torn-reads)))))))))))))))))

(def (weaver-marlin-fixture-report->hash r)
  (hash ("ok"                                 (.@ r ok?))
        ("wave_winner_mode"                   (symbol->string (.@ r wave-winner-mode)))
        ("drain_baseline_us"                  (.@ r drain-baseline-us))
        ("winner_wave_us"                     (.@ r winner-wave-us))
        ("speedup_vs_drain"                   (.@ r speedup-vs-drain))
        ("sparse_moe_lamport_us"              (.@ r sparse-moe-lamport-us))
        ("gdn_cow_lamport_us"                 (.@ r gdn-cow-lamport-us))
        ("super_attn_lamport_us"              (.@ r super-attn-lamport-us))
        ("cow_parent_states_intact"           (.@ r cow-parent-states-intact?))
        ("cross_tier_transitions_verified"    (.@ r cross-tier-transitions-verified))
        ("cross_tier_all_silent_blocked"      (.@ r cross-tier-all-silent-blocked?))
        ("cross_tier_all_digest_parity"       (.@ r cross-tier-all-digest-parity?))
        ("cross_tier_staging_bytes_saved"     (.@ r cross-tier-staging-bytes-saved))
        ("real_uploaded_bytes"                (.@ r real-uploaded-bytes))
        ("output_nonzero_words"               (.@ r output-nonzero-words))
        ("output_nan_inf_words"               (.@ r output-nan-inf-words))
        ("megakernel_422_blocked"             (.@ r megakernel-422-blocked?))
        ("reward_hack_422_blocked"            (.@ r reward-hack-422-blocked?))
        ("cow_destructive_fusion_422_blocked" (.@ r cow-destructive-fusion-422-blocked?))
        ("silent_cross_tier_422_blocked"      (.@ r silent-cross-tier-422-blocked?))
        ("revoked_marlin_422_blocked"         (.@ r revoked-marlin-422-blocked?))
        ("stale_cas_409_blocked"              (.@ r stale-cas-409-blocked?))
        ("mid_turn_staged"                    (.@ r mid-turn-staged?))
        ("mid_turn_zero_tears"                (.@ r mid-turn-zero-tears?))
        ("formal_l1_cas_skip"                 (.@ r formal-l1-cas-skip?))
        ("tcp_wire_roundtrip_ok"              (.@ r tcp-wire-roundtrip-ok?))
        ("initial_epoch"                      (.@ r initial-epoch))
        ("epoch_after_weaver"                 (.@ r epoch-after-weaver))
        ("epoch_after_cow_gdn"                (.@ r epoch-after-cow-gdn))
        ("epoch_after_marlin"                 (.@ r epoch-after-marlin))
        ("final_donor_rows"                   (.@ r final-donor-rows))
        ("final_m_cone_rows"                  (.@ r final-m-cone-rows))
        ("weight_reloads"                     (.@ r weight-reloads))
        ("torn_reads"                         (.@ r torn-reads))))

(def (weaver-marlin-fixture-report->json r) => :string
  (:- (json->string (weaver-marlin-fixture-report->hash r)) :string))
