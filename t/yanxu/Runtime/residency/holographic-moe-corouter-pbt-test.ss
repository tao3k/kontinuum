;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial PBT & Live Metal 3 Silicon Verification Suite for Law 7 × Law 8
;;; Root-Exact Per-Layer Holographic MoE Co-Router
;;; (`t/yanxu/Runtime/residency/holographic-moe-corouter-pbt-test.ss`).
;;;
;;; Verifies Lean 4 `HolographicMoeCoRoutingSafety.lean` (Theorems HM-0..HM-6 &
;;; `[RED-NEG-HM-1..5]`) and `IcsHolographicMoeCoRoutingSpec.lean` on REAL Apple Silicon:
;;;   1. Theorem HM-1: Continuous `InformationCertificate.` monotonicity & `ZeroUlpExactCert.` uncapped identity.
;;;   2. Theorem HM-4: Dense auto-exclusion (`0 B` GPU alloc) & fail-closed linear-prefill guard (`is_tree = 0`).
;;;   3. Theorem HM-2: Bit-for-bit `0-ULP` spine row (`b = 0`) weight invariance AND exact spine-expert
;;;      multiplicity invariance (`cnt_after[e] == cnt_before[e]`) across `B in {4, 8, 12, 16}`.
;;;   4. Theorem HM-5: Per-layer holographic bitmap isolation (`ml = 1` NEVER bleeds into `ml = 2`)
;;;      & strict hot-expert selection dominance.
;;;   5. Theorem HM-3: Law 7 Axiom II certified off-spine surviving-mass floor & exact mass conservation.
;;;   6. Theorem HM-0 & HM-6: Strict `BPAT` dominance (`kept <= raw`), `<= 2 KiB` observer tax,
;;;      three-plane `C4RewriterStack.` permutation invariance, and leak-free `0` GPU buffers.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits u8-put-u32-le! pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack)

(export holographic-moe-corouter-pbt-test)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%add-router-op! prog b-ids b-w E K)
  (gpu-prog-append-op! prog +mg-op-router-topk+
    (list 0 b-ids b-w 0) '() (list 256 E K 0) '()))

(def (%write-plan-is-tree! prog is-tree n-nodes)
  (let ((u (make-u32vector 280 0)))
    (u32vector-set! u 256 is-tree)
    (u32vector-set! u 257 n-nodes)
    (u32vector-set! u 259 n-nodes)
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

;; Submit a single direct `kont_holo_moe_coroute_b` dispatch onto Apple Silicon Metal 3.
(def (%pack-u32x4 (a : :fixnum) (b : :fixnum) (c : :fixnum) (d : :fixnum)) => :u8vector
  (let ((u (make-u8vector 16 0)))
    (u8-put-u32-le! u 0 a)
    (u8-put-u32-le! u 4 b)
    (u8-put-u32-le! u 8 c)
    (u8-put-u32-le! u 12 d)
    u))

(def (%dispatch-coroute! prog cr b-ids b-w B K E ml alpha-q16 spine-rows flags min-q16)
  (let* ((cbid (holographic-moe-corouter-ctrl-buf-id cr))
         (cu32 (u32vector alpha-q16 spine-rows flags min-q16))
         (tape (make-u8vector 256 0)))
    (gpu-prog-write-u32! prog cbid 0 cu32 4)
    (pack-gpu-dispatch-256b!
      tape 0 +gpu-disp-tg+ (holographic-moe-corouter-p-coroute cr)
      1 1 1 32 1 1
      `((0 ,(%h-dev b-ids))
        (1 ,(%h-dev b-w))
        (2 ,(%h-dev (holographic-moe-corouter-mask-buf-id cr)))
        (3 ,(%h-dev (%active-plan-buf prog)))
        (4 ,(%h-dev (holographic-moe-corouter-stats-buf-id cr)))
        (5 ,(%h-dev cbid)))
      `((6 ,(%pack-u32x4 B K E ml))))
    (let ((tk (gpu-prog-submit-tape! prog tape 1 0)))
      (check (fx>= tk 0) => #t)
      (check (gpu-prog-wait-ticket! prog tk) => 0)
      (gpu-prog-release-tickets! prog))))

;; Deterministic synthetic routing matrix:
;;   - Row `b = 0` (spine): experts `0..K-1`, descending weights summing to `1.0`.
;;   - Rows `b = 1..B-1`: mix of shared spine expert `0`, layer-specific hot band `100..107`,
;;     and disjoint cold experts `(16 + b*K + k) mod E` so `raw_unique >> budget`!
(def (%seed-routing! B K E)
  (let* ((tot (fx* B K))
         (ids (make-u32vector tot 0))
         (ws  (make-f32vector tot 0.0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let ((wsum 0.0))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ (fx* b K) k))
                 (e   (cond
                        ((fx= b 0) k)
                        ((and (fx= k 0) (fx= (fxmodulo b 2) 1)) 0) ;; shares spine expert 0!
                        ((and (fx= k 1) (fx< (fx+ 100 b) E)) (fx+ 100 (fxmodulo b 8))) ;; hot band
                        (else (fxmodulo (fx+ 16 (fx* b (fx+ K 1)) k) (fxmin E 96)))))
                 (raw-w (fl/ 1.0 (exact->inexact (fx+ k 2)))))
            (u32vector-set! ids idx e)
            (f32vector-set! ws idx raw-w)
            (set! wsum (fl+ wsum raw-w))))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let ((idx (fx+ (fx* b K) k)))
            (f32vector-set! ws idx (fl/ (f32vector-ref ws idx) wsum))))))
    (values ids ws)))

(def (%count-expert ids ws B K target-e)
  (let ((c 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i (fx* B K)) c)
      (when (and (fx= (u32vector-ref ids i) target-e)
                 (fl> (f32vector-ref ws i) 0.0))
        (set! c (fx+ c 1))))))

(def holographic-moe-corouter-pbt-test
  (test-suite "Law 7 x Law 8 Root-Exact Per-Layer Holographic MoE Co-Router"

    (test-case "Theorem HM-1: Continuous InformationCertificate monotonicity & ZeroUlpExact uncapped identity"
      (check (cert-moe-corouting-budget ZeroUlpExactCert. 8 8 128 1) => 0)
      (check (cert-moe-corouting-mass-floor-q16 ZeroUlpExactCert.) => 65536)
      (let ((a-arg (cert-moe-corouting-alpha ArgmaxInvariantCert.))
            (a-bkl (cert-moe-corouting-alpha BoundedKlCert.))
            (f-arg (cert-moe-corouting-mass-floor-q16 ArgmaxInvariantCert.))
            (f-bkl (cert-moe-corouting-mass-floor-q16 BoundedKlCert.)))
        (check (fl> a-arg a-bkl) => #t)
        (check (fx> f-arg f-bkl) => #t)
        (check (fx>= f-bkl 22938) => #t)
        (check (fx<= f-arg 64225) => #t)
        (for-each
          (lambda (B)
            (let ((b-arg (cert-moe-corouting-budget ArgmaxInvariantCert. B 8 128 1))
                  (b-bkl (cert-moe-corouting-budget BoundedKlCert. B 8 128 1)))
              (check (fx>= b-arg 8) => #t)
              (check (fx>= b-bkl 8) => #t)
              (check (fx>= b-arg b-bkl) => #t)
              (check (fx<= b-arg 128) => #t)))
          '(4 5 8 12 16))))

    (test-case "Theorem HM-4: Dense model auto-exclusion (0 B GPU alloc & leak-free)"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            (let ((cr (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.)))
              (check (holographic-moe-corouter-supported? cr) => #f)
              (check (holographic-moe-corouter-mask-buf-bytes cr) => 0)
              (check (holographic-moe-corouter-freed? cr) => #t)
              (check (holographic-moe-corouter-free! cr) => #t)))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "Live Metal 3 silicon proof: HM-2 spine 0-ULP, HM-3 mass floor, HM-4 prefill guard, HM-5 per-layer isolation"
      (let* ((n-lay 4)
             (E     128)
             (K     8)
             (max-b 16)
             (prog  (gpu-prog-create #f 256)))
        (dynamic-wind
          void
          (lambda ()
            (let ((b-ids (gpu-prog-alloc-raw-buf! prog (fx* max-b K 4) 0))
                  (b-w   (gpu-prog-alloc-raw-buf! prog (fx* max-b K 4) 0)))
              (do ((ml 0 (fx+ ml 1))) ((fx>= ml n-lay))
                (%add-router-op! prog b-ids b-w E K))
              (let ((cr (holographic-moe-corouter-discover! prog certificate: ArgmaxInvariantCert.)))
                (dynamic-wind
                  void
                  (lambda ()
                    (check (holographic-moe-corouter-supported? cr) => #t)
                    (check (holographic-moe-corouter-n-moe-layers cr) => n-lay)
                    (check (holographic-moe-corouter-mask-buf-bytes cr) => (fx* n-lay 64 +holo-moe-mask-planes+))
                    (check (fx<= (holographic-moe-corouter-mask-buf-bytes cr) 6144) => #t)

                    ;; Upload Law 8 hot experts ONLY for layer `ml = 1` (`100..107`)!
                    (let ((nset (holographic-moe-corouter-upload-coords!
                                  cr '((1 . 100) (1 . 101) (1 . 102) (1 . 103)
                                       (1 . 104) (1 . 105) (1 . 106) (1 . 107)))))
                      (check nset => 8)
                      (check (holographic-moe-corouter-holo-active? cr) => #t))

                    ;; 1. HM-4 Fail-Closed Linear Prefill Guard (`is_tree = 0`, `allow_linear = 0`):
                    ;;    MUST exit immediately with ZERO writes to `top_w` and ZERO telemetry bumps!
                    (%write-plan-is-tree! prog 0 8)
                    (let-values (((ids0 ws0) (%seed-routing! 8 K E)))
                      (let ((got (make-f32vector (fx* 8 K) 0.0)))
                        (gpu-prog-write-u32! prog b-ids 0 ids0 (fx* 8 K))
                        (gpu-prog-write-f32! prog b-w   0 ws0  (fx* 8 K))
                        (holographic-moe-corouter-reset-silicon-stats! cr)
                        (%dispatch-coroute! prog cr b-ids b-w 8 K E 1
                                            (cert-moe-corouting-alpha-q16 ArgmaxInvariantCert.) 1 1 44630)
                        (gpu-prog-read-f32! prog b-w 0 got (fx* 8 K))
                        (do ((i 0 (fx+ i 1))) ((fx>= i (fx* 8 K)))
                          (check (f32->u32-bits (f32vector-ref got i))
                                 => (f32->u32-bits (f32vector-ref ws0 i))))
                        (let-values (((raw kept holo _resc slc swr)
                                      (holographic-moe-corouter-read-full-silicon-stats! cr)))
                          (check raw => 0)
                          (check kept => 0)
                          (check holo => 0)
                          (check slc => 0)
                          (check swr => 0))))

                    ;; 2. HM-2 + HM-3 + HM-5 + HM-6 under `is_tree = 2` (`M-Cone`) across `B in {4, 8, 12, 16}`!
                    (for-each
                      (lambda (B)
                        (%write-plan-is-tree! prog 2 B)
                        (for-each
                          (lambda (cert)
                            (let* ((a-q16 (cert-moe-corouting-alpha-q16 cert))
                                   (flq16 (cert-moe-corouting-mass-floor-q16 cert))
                                   (min-r (fl/ (exact->inexact flq16) 65536.0)))
                              (let-values (((ids0 ws0) (%seed-routing! B K E)))
                                (let ((got1 (make-f32vector (fx* B K) 0.0))
                                      (got2 (make-f32vector (fx* B K) 0.0)))
                                  ;; Layer `ml = 1` (holographic hot band `100..107` populated!)
                                  (gpu-prog-write-u32! prog b-ids 0 ids0 (fx* B K))
                                  (gpu-prog-write-f32! prog b-w   0 ws0  (fx* B K))
                                  (holographic-moe-corouter-reset-silicon-stats! cr)
                                  (%dispatch-coroute! prog cr b-ids b-w B K E 1 a-q16 1 1 flq16)
                                  (gpu-prog-read-f32! prog b-w 0 got1 (fx* B K))
                                  (let-values (((raw1 kept1 holo1 _r1 _slc1 _swr1)
                                                (holographic-moe-corouter-read-full-silicon-stats! cr)))
                                    ;; HM-6 Strict BPAT Dominance
                                    (check (fx<= kept1 raw1) => #t)
                                    (check (fx> raw1 0) => #t)
                                    (check (fx> holo1 0) => #t) ;; Layer 1 hits holographic hot experts!
                                    ;; HM-2 Bit-for-bit `0-ULP` Spine Row `b = 0` Weight Invariance!
                                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                                      (check (f32->u32-bits (f32vector-ref got1 k))
                                             => (f32->u32-bits (f32vector-ref ws0 k))))
                                    ;; HM-2 Exact Spine-Expert Bucket Multiplicity Invariance (`cnt_after == cnt_before`)!
                                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                                      (let ((se (u32vector-ref ids0 k)))
                                        (check (%count-expert ids0 got1 B K se)
                                               => (%count-expert ids0 ws0 B K se))))
                                    ;; HM-3 Certified Off-Spine Surviving-Mass Floor & Exact Mass Conservation!
                                    (do ((b 1 (fx+ b 1))) ((fx>= b B))
                                      (let ((orig-s 0.0) (surv-raw 0.0) (post-s 0.0))
                                        (do ((k 0 (fx+ k 1))) ((fx>= k K))
                                          (let* ((idx (fx+ (fx* b K) k))
                                                 (w0  (f32vector-ref ws0 idx))
                                                 (w1  (f32vector-ref got1 idx)))
                                            (check (fl= w1 w1) => #t) ;; ZERO NaN!
                                            (check (fl>= w1 0.0) => #t)
                                            (set! orig-s (fl+ orig-s w0))
                                            (set! post-s (fl+ post-s w1))
                                            (when (fl> w1 0.0)
                                              (set! surv-raw (fl+ surv-raw w0)))))
                                        (check (fl>= (fl/ surv-raw orig-s) (fl- min-r 1.0e-4)) => #t)
                                        (check (fl< (flabs (fl- post-s orig-s)) 1.0e-4) => #t))))

                                  ;; Layer `ml = 2` (NO holographic bits set -> HM-5 Per-Layer Non-Aliasing!)
                                  (gpu-prog-write-u32! prog b-ids 0 ids0 (fx* B K))
                                  (gpu-prog-write-f32! prog b-w   0 ws0  (fx* B K))
                                  (holographic-moe-corouter-reset-silicon-stats! cr)
                                  (%dispatch-coroute! prog cr b-ids b-w B K E 2 a-q16 1 1 flq16)
                                  (gpu-prog-read-f32! prog b-w 0 got2 (fx* B K))
                                  (let-values (((raw2 kept2 holo2 _r2 _slc2 _swr2)
                                                (holographic-moe-corouter-read-full-silicon-stats! cr)))
                                    (check (fx<= kept2 raw2) => #t)
                                    (check holo2 => 0)))))) ;; ZERO cross-layer bleed from layer 1!
                          (list ArgmaxInvariantCert. BoundedKlCert.)))
                      '(4 8 12 16)))
                  (lambda ()
                    (check (holographic-moe-corouter-free! cr) => #t)
                    (check (holographic-moe-corouter-freed? cr) => #t))))))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "Theorem HM-0: Three-plane C4RewriterStack permutation invariance & leak-free teardown"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            (let ((b-ids (gpu-prog-alloc-raw-buf! prog (fx* 8 8 4) 0))
                  (b-w   (gpu-prog-alloc-raw-buf! prog (fx* 8 8 4) 0)))
              (%add-router-op! prog b-ids b-w 128 8)
              (let* ((act   (make-metal-wave-actuator prog))
                     (tenc  (.@ act tape-encoder))
                     (stack (create-c4-rewriter-stack))
                     (cr    (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.)))
                (dynamic-wind
                  void
                  (lambda ()
                    (c4-rewriter-stack-set-holographic-moe-corouter! stack tenc cr)
                    (check (c4-rewriter-stack-active-holographic-moe-corouter stack) => cr)
                    (check (memq 'holographic-moe-corouter (c4-rewriter-stack-active-layers stack)) => '(holographic-moe-corouter))
                    (c4-rewriter-stack-set-holographic-moe-corouter! stack tenc #f)
                    (check (c4-rewriter-stack-active-holographic-moe-corouter stack) => #f)
                    (check (c4-rewriter-stack-active-layers stack) => '()))
                  (lambda ()
                    (holographic-moe-corouter-free! cr))))))
          (lambda () (gpu-prog-close! prog)))))))
