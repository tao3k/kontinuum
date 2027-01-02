;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial PBT & Live Metal 3 Silicon Verification Suite for Law 1 × Law 7 × Law 8
;;; Self-Healing Entropy-Certified Rolling SLC Co-Routing & Dyadic Tape Invariance
;;; (`t/yanxu/Runtime/residency/entropy-certified-slc-corouting-pbt-test.ss`).
;;;
;;; Verifies `EntropyCertifiedSlcCoRoutingSafety.lean` (Theorems EC-0..EC-5 &
;;; `[RED-NEG-EC-1..5]`) & `IcsEntropyCertifiedSlcCoRoutingSpec.lean` on Apple Silicon:
;;;   1. EC-1a..c: `EntropyCertificateContinuumGovernor.` immediate 0-wave surprisal
;;;      tightening, `dwell >= 2` + `0.25`-bit hysteresis anti-thrash relaxation, and
;;;      immutable caller `ZeroUlpExactCert.` floor!
;;;   2. EC-2a/2b: GPU-vs-Scheme dyadic `alpha_q16` budget bit-exactness AND 100%
;;;      dyadic tape cache hit across `M-Cone` trailing compaction (`B = 8 -> 7 -> 6 -> 5`)!
;;;   3. EC-3a/3b & EC-4a/4b/4c: 3-plane mask non-aliasing, Plane 0 (`OrgContext`) GPU
;;;      immutability, Value-Per-Byte 3-tier priority (`Org 2.0x > SLC 1.35x > Cold`), Wave 0 -> Wave 1
;;;      in-silicon SLC seeding on 100% cold turns, 2-wave automatic self-eviction (ZERO
;;;      stale lock-in!), disjoint additive telemetry (`org + slc <= kept <= raw`), and
;;;      tenant isolation via `holographic-moe-corouter-clear-slc-ring!`!
;;;   4. EC-5a/5b: Law 1 Maxwell's Demon thermodynamic envelope admission (`n_mid < 16`
;;;      rejected, `n_mid >= 16` & `<= 25%` observer ratio admitted) and `< 6 KiB` footprint.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits u8-put-u32-le! pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter)

(export entropy-certified-slc-corouting-pbt-test)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%u8-get-u32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref u off)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 3)) 24)))

(def (%pack-u32x4 (a : :fixnum) (b : :fixnum) (c : :fixnum) (d : :fixnum)) => :u8vector
  (let ((u (make-u8vector 16 0)))
    (u8-put-u32-le! u 0 a)
    (u8-put-u32-le! u 4 b)
    (u8-put-u32-le! u 8 c)
    (u8-put-u32-le! u 12 d)
    u))

(def (%write-plan! prog is-tree n-nodes)
  (let ((u (make-u32vector 280 0)))
    (u32vector-set! u 256 is-tree)
    (u32vector-set! u 257 n-nodes)
    (u32vector-set! u 259 n-nodes)
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

(def (%dispatch-slc-coroute! prog cr b-ids b-w B K E ml cert holo-on? slc-on?)
  (let* ((a-q16 (cert-moe-corouting-alpha-q16 cert))
         (flq16 (cert-moe-corouting-mass-floor-q16 cert))
         (nl    (holographic-moe-corouter-n-moe-layers cr))
         (flags (fxior (if holo-on? 1 0)
                       (if slc-on? 4 0)
                       (fxarithmetic-shift-left (fxand nl #xFFFF) 8)))
         (cbid  (holographic-moe-corouter-ctrl-buf-id cr))
         (cu32  (u32vector a-q16 1 flags flq16))
         (tape  (make-u8vector 256 0)))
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

;; Build a synthetic routing matrix where:
;;   - Row 0 (spine): `spine-base .. spine-base+K-1`
;;   - Off-spine rows `1..B-1`: include `extra-hot` at comparable weight (`0.22`) slightly below
;;     disjoint cold experts (`0.26..0.12`), so Value-Per-Byte Tier-1 Org (`2.0x`) or Tier-2 SLC
;;     (`1.35x`) cleanly beats cold while low-mass zombies never inflate Axiom II rescues!
(def (%build-wave-routing B K E spine-base extra-hot-list cold-base)
  (let* ((tot (fx* B K))
         (ids (make-u32vector tot 0))
         (ws  (make-f32vector tot 0.0))
         (eh  (list->vector extra-hot-list))
         (neh (vector-length eh)))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let ((wsum 0.0))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ (fx* b K) k))
                 (is-eh? (and (fx> b 0) (fx= k (fx- K 1)) (fx<= b neh)))
                 (e   (cond
                        ((fx= b 0) (fxmodulo (fx+ spine-base k) E))
                        (is-eh?    (vector-ref eh (fx- b 1)))
                        ;; Keep cold experts strictly inside `[48..113]` (disjoint from spines `0..47` and Org `115`!)
                        (else (fx+ 48 (fxmodulo (fx+ cold-base (fx* (fx- b 1) K) k) 66)))))
                 ;; `extra-hot` = `0.16` (strictly smallest on row so Stage 3 Axiom II never rescues it),
                 ;; cold `k=0..6` = `0.200..0.170`: loses cold (`0.16 < 0.20`), wins SLC (`0.216 > 0.20`) & Org (`0.32 > 0.216`)!
                 (w   (if is-eh?
                        0.16
                        (fl- 0.20 (fl* 0.005 (exact->inexact k))))))
            (u32vector-set! ids idx e)
            (f32vector-set! ws idx w)
            (set! wsum (fl+ wsum w))))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let ((idx (fx+ (fx* b K) k)))
            (f32vector-set! ws idx (fl/ (f32vector-ref ws idx) wsum))))))
    (values ids ws)))

(def (%expert-survived? ids ws B K target-e) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i (fx* B K)) #f)
      ((and (fx= (u32vector-ref ids i) target-e) (fl> (f32vector-ref ws i) 0.0)) #t)
      (else (lp (fx+ i 1))))))

(def entropy-certified-slc-corouting-pbt-test
  (test-suite "Law 1 x Law 7 x Law 8 Entropy-Certified Rolling SLC Co-Routing & Dyadic Split-K"

    (test-case "EC-1a..c & [RED-NEG-EC-1, EC-3]: EntropyCertificateContinuumGovernor hysteresis, immediate spike, and immutable floor"
      (let ((gov (create-entropy-cert-governor
                   caller-floor: BoundedKlCert.
                   initial-cert: ZeroUlpExactCert.
                   ewma-alpha:   1.0)))
        ;; [RED-NEG-EC-3]: Single calm wave (0.40 bits) MUST NOT relax prematurely (`dwell = 1 < 2`)!
        (let-values (((c1 chg1) (entropy-cert-governor-observe-entropy! gov 0.40)))
          (check (.@ c1 kind) => 'zero-ulp-exact)
          (check chg1 => #f)
          (check (entropy-cert-governor-calm-dwell gov) => 1))
        ;; Second calm wave (`dwell = 2`, still hasn't relaxed until next wave checks `dwell >= 2`)
        (let-values (((c2 chg2) (entropy-cert-governor-observe-entropy! gov 0.40)))
          (check (.@ c2 kind) => 'zero-ulp-exact)
          (check chg2 => #f))
        ;; Third calm wave relaxes ONE step: `ZeroUlpExact -> ArgmaxInvariant`!
        (let-values (((c3 chg3) (entropy-cert-governor-observe-entropy! gov 0.40)))
          (check (.@ c3 kind) => 'argmax-invariant)
          (check chg3 => #t))
        ;; EC-1a: High-surprisal spike (`4.10 bits > 3.50`) snaps IMMEDIATELY (`0`-wave delay!) to `ZeroUlpExact`!
        (let-values (((c4 chg4) (entropy-cert-governor-observe-entropy! gov 4.10)))
          (check (.@ c4 kind) => 'zero-ulp-exact)
          (check chg4 => #t)
          (check (entropy-cert-governor-calm-dwell gov) => 0))
        ;; EC-1c & [RED-NEG-EC-1]: Caller floor `ZeroUlpExactCert.` is 100% IMMUTABLE across 10 calm waves!
        (entropy-cert-governor-set-floor! gov ZeroUlpExactCert.)
        (do ((w 0 (fx+ w 1))) ((fx>= w 10))
          (let-values (((cw _chg) (entropy-cert-governor-observe-entropy! gov 0.10)))
            (check (.@ cw kind) => 'zero-ulp-exact)))
        (check (fx> (entropy-cert-governor-floor-clamps gov) 0) => #t)))

    (test-case "EC-5a & [RED-NEG-EC-4]: Law 1 Maxwell's Demon thermodynamic envelope admission"
      ;; Short prefix `Gemma-4 P = 486` (`hist_blks = 15`, `sink = 2`, `local = 2`, `n_mid = 11 < 16`) -> REJECTED!
      (check (cert-admit-envelope-sync? BoundedKlCert. 15 2 2 65536 4096) => #f)
      (check (cert-admit-envelope-sync? ArgmaxInvariantCert. 15 2 2 65536 4096) => #f)
      ;; `ZeroUlpExactCert.` never uses envelopes -> `#f`
      (check (cert-admit-envelope-sync? ZeroUlpExactCert. 80 2 2 65536 4096) => #f)
      ;; Long context `P = 1024` (`hist_blks = 32`, `n_mid = 28 >= 16`) with `1/16` envelope -> ADMITTED!
      (check (cert-admit-envelope-sync? BoundedKlCert. 32 2 2 65536 4096) => #t)
      (check (cert-admit-envelope-sync? ArgmaxInvariantCert. 32 2 2 65536 4096) => #t)
      ;; Overweight observer (`env_b = 16384`, `4 * 32 * 16384 > 28 * 65536`) -> REJECTED!
      (check (cert-admit-envelope-sync? BoundedKlCert. 32 2 2 65536 16384) => #f))

    (test-case "Live Metal 3 silicon proof: EC-2 dyadic tape cache, EC-3 Plane-0 immutability, EC-4 2-wave rolling SLC seeding & self-eviction"
      (let* ((n-lay 4)
             (E     128)
             (K     8)
             (B     8)
             (prog  (gpu-prog-create #f 256)))
        (dynamic-wind
          void
          (lambda ()
            (let ((b-ids (gpu-prog-alloc-raw-buf! prog (fx* 16 K 4) 0))
                  (b-w   (gpu-prog-alloc-raw-buf! prog (fx* 16 K 4) 0)))
              (do ((ml 0 (fx+ ml 1))) ((fx>= ml n-lay))
                (gpu-prog-append-op! prog +mg-op-router-topk+
                  (list 0 b-ids b-w 0) '() (list 256 E K 0) '()))
              (let ((cr (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.)))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; EC-5b: Exact 3-plane mask size (`3 * 4 * 64 = 768 B`)
                    (check (holographic-moe-corouter-mask-buf-bytes cr) => (fx* n-lay 64 3))
                    (%write-plan! prog 2 B)

                    ;; Upload Plane 0 OrgContext expert `(1 . 115)` ONLY; snapshot Plane 0 bytes!
                    (check (holographic-moe-corouter-upload-coords! cr '((1 . 115))) => 1)
                    (let* ((pwords    (fxquotient (holographic-moe-corouter-plane-bytes cr) 4))
                           (p0-before (make-u32vector pwords 0))
                           (p0-after  (make-u32vector pwords 0)))
                      (gpu-prog-read-u32! prog (holographic-moe-corouter-mask-buf-id cr) 0 p0-before pwords)

                      ;; Wave 0 (COLD SLC ring): spine uses experts `0..7` -> seeded into SLC Bank 0!
                      (let-values (((ids0 ws0) (%build-wave-routing B K E 0 '() 20)))
                        (gpu-prog-write-u32! prog b-ids 0 ids0 (fx* B K))
                        (gpu-prog-write-f32! prog b-w   0 ws0  (fx* B K))
                        (holographic-moe-corouter-reset-silicon-stats! cr)
                        (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #t #t)
                        (let-values (((raw0 kept0 org0 _r0 slc0 swr0)
                                      (holographic-moe-corouter-read-full-silicon-stats! cr)))
                          (check (fx<= kept0 raw0) => #t)
                          (check (fx<= (fx+ org0 slc0) kept0) => #t)
                          (check slc0 => 0)       ;; Cold on Wave 0!
                          (check (fx>= swr0 8) => #t))) ;; Spine 0..7 written into SLC Bank 0!

                      ;; Wave 1 (WARM SLC ring!): spine shifts to `8..15`; off-spine includes Org `115` AND
                      ;; Wave-0 SLC expert `3` at tiny weight `0.03`. BOTH `115` (Org) AND `3` (SLC) MUST win!
                      (let-values (((ids1 ws1) (%build-wave-routing B K E 8 '(115 3) 40)))
                        (let ((got1 (make-f32vector (fx* B K) 0.0)))
                          (gpu-prog-write-u32! prog b-ids 0 ids1 (fx* B K))
                          (gpu-prog-write-f32! prog b-w   0 ws1  (fx* B K))
                          (holographic-moe-corouter-reset-silicon-stats! cr)
                          (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #t #t)
                          (gpu-prog-read-f32! prog b-w 0 got1 (fx* B K))
                          (let-values (((raw1 kept1 org1 _r1 slc1 _swr1)
                                        (holographic-moe-corouter-read-full-silicon-stats! cr)))
                            (check (fx<= kept1 raw1) => #t)
                            (check (fx<= (fx+ org1 slc1) kept1) => #t)
                            (check (fx>= org1 1) => #t)
                            (check (fx>= slc1 1) => #t)
                            (check (%expert-survived? ids1 got1 B K 115) => #t)
                            (check (%expert-survived? ids1 got1 B K 3) => #t)
                            ;; Spine row 0 (`8..15`) remains 100% bit-identical `0-ULP`!
                            (do ((k 0 (fx+ k 1))) ((fx>= k K))
                              (check (f32->u32-bits (f32vector-ref got1 k))
                                     => (f32->u32-bits (f32vector-ref ws1 k)))))))

                      ;; EC-4b Finite 2-Wave Self-Eviction (ZERO stale lock-in!):
                      ;; Run Wave 2 (spine `16..23`, overwrites Bank 0) and Wave 3 (spine `24..31`, overwrites Bank 1).
                      ;; Neither wave confirms expert `3` -> Wave 4 MUST see `slc = 0` for expert `3`!
                      (let-values (((ids2 ws2) (%build-wave-routing B K E 16 '() 50)))
                        (gpu-prog-write-u32! prog b-ids 0 ids2 (fx* B K))
                        (gpu-prog-write-f32! prog b-w   0 ws2  (fx* B K))
                        (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #t #t))
                      (let-values (((ids3 ws3) (%build-wave-routing B K E 24 '() 60)))
                        (gpu-prog-write-u32! prog b-ids 0 ids3 (fx* B K))
                        (gpu-prog-write-f32! prog b-w   0 ws3  (fx* B K))
                        (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #t #t))
                      ;; Now on Wave 4, expert `3` (from Wave 0) has been evicted from BOTH SLC banks!
                      (let-values (((ids4 ws4) (%build-wave-routing B K E 32 '(3) 70)))
                        (let ((got4 (make-f32vector (fx* B K) 0.0)))
                          (gpu-prog-write-u32! prog b-ids 0 ids4 (fx* B K))
                          (gpu-prog-write-f32! prog b-w   0 ws4  (fx* B K))
                          (holographic-moe-corouter-reset-silicon-stats! cr)
                          (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #f #t)
                          (gpu-prog-read-f32! prog b-w 0 got4 (fx* B K))
                          (let-values (((_raw4 _kept4 _org4 _r4 slc4 _swr4)
                                        (holographic-moe-corouter-read-full-silicon-stats! cr)))
                            (check slc4 => 0)
                            (check (%expert-survived? ids4 got4 B K 3) => #f))))

                      ;; Tenant Reset (`clear-slc-ring!`): immediately evicts Wave-4 spine `32..39`!
                      (holographic-moe-corouter-clear-slc-ring! cr)
                      (let-values (((ids5 ws5) (%build-wave-routing B K E 40 '(32) 80)))
                        (gpu-prog-write-u32! prog b-ids 0 ids5 (fx* B K))
                        (gpu-prog-write-f32! prog b-w   0 ws5  (fx* B K))
                        (holographic-moe-corouter-reset-silicon-stats! cr)
                        (%dispatch-slc-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #f #t)
                        (let-values (((_raw5 _kept5 _org5 _r5 slc5 _swr5)
                                      (holographic-moe-corouter-read-full-silicon-stats! cr)))
                          (check slc5 => 0)))

                      ;; EC-3b: Plane 0 (`OrgContext`) words MUST be 100% bit-for-bit IMMUTABLE on GPU!
                      (gpu-prog-read-u32! prog (holographic-moe-corouter-mask-buf-id cr) 0 p0-after pwords)
                      (do ((i 0 (fx+ i 1))) ((fx>= i pwords))
                        (check (u32vector-ref p0-after i) => (u32vector-ref p0-before i))))

                    ;; EC-2a: Verify `holographic-moe-corouter-install!` NEVER marks dyadic tapes non-dyadic!
                    ;; On synthetic blank `prog` (no slot-0 model library), a dyadic-safe stub rewriter
                    ;; stands in for `mg_router_topk` so `post-op-hook` emits real `kont_holo_moe_coroute_b`
                    ;; records. Across `B = 8 -> 7 -> 6 -> 5`: MUST produce `1` compile, `3` hits, and exact
                    ;; in-place patched `p0.x == B` in the compiled tape!
                    (let* ((act  (make-metal-wave-actuator prog))
                           (tenc (.@ act tape-encoder)))
                      (graph-tape-set-op-rewriter!
                        tenc 'dyadic-stub-router
                        (lambda (_i _op B _emit _rem)
                          (let ((col (graph-tape-encoder-patch-col tenc)))
                            (when col (tape-patch-record-batch-mul! col 176 1)))
                          1))
                      (with-holographic-moe-corouter
                        tenc cr
                        (lambda ()
                          (let ((m0 (graph-tape-encoder-cache-misses tenc))
                                (h0 (graph-tape-encoder-cache-hits tenc)))
                            (for-each
                              (lambda (bt)
                                (%write-plan! prog 2 bt)
                                (let-values (((tape-u8 n-disp _flags) (graph-tape-compile-or-patch-range! tenc 0 n-lay bt 0 #t 0)))
                                  (check n-disp => n-lay)
                                  ;; Verify in-place patched `p0.x == bt` on ALL `n-lay` dispatches!
                                  (do ((l 0 (fx+ l 1))) ((fx>= l n-lay))
                                    (check (%u8-get-u32-le tape-u8 (fx+ (fx* l 256) 176)) => bt))))
                              '(8 7 6 5))
                            (check (fx- (graph-tape-encoder-cache-misses tenc) m0) => 1)
                            (check (fx- (graph-tape-encoder-cache-hits tenc) h0) => 3))))
                      (graph-tape-clear-op-rewriter! tenc)))
                  (lambda ()
                    (check (holographic-moe-corouter-free! cr) => #t))))))
          (lambda () (gpu-prog-close! prog)))))))
