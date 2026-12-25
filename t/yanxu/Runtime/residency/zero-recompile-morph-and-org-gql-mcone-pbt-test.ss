;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Adversarial Metal 3 Silicon PBT for Law 1 x Law 3 x Law 4 x Law 5 x Law 7 x Law 8:
;;; Zero-Recompile In-Place GPU Certificate Morphing & Deep `OrgContext` x `ISO GQL`
;;; `EMUU-KV` + `CertifiedSuper32` + `HolographicMoeCoRouter.` + `K = 1` `M-Cone`
;;; (`Theorems ZM-0, ZM-1a..1d, OG-1a..1c, OG-2a..2d` & `[RED-NEG-ZM-1..5]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/certified-envelope-sync
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv
        :tao3k/kontinuum/runtime/residency/epistemic-chat-org-gql-mcone)

(export zero-recompile-morph-and-org-gql-mcone-pbt-test)

(def (%make-synth-section id stratum rank after-ids text (dlevel 'l3))
  (make-ics-org-section-slice
    id "test/org.org" stratum rank after-ids dlevel
    (string-append "dig-" id) (string-append "raw-" id) 0 (string-length text) text))

(def (%build-synth-gqa-prog (kv-cap : :fixnum) (h-q : :fixnum) (h-kv : :fixnum) (dim : :fixnum))
  (let* ((prog (gpu-prog-create #f kv-cap))
         (qb   (gpu-prog-alloc-raw-buf! prog (* 16 h-q dim 4) 0))
         (kb   (gpu-prog-alloc-raw-buf! prog (* kv-cap h-kv dim 2) 0))
         (vb   (gpu-prog-alloc-raw-buf! prog (* kv-cap h-kv dim 2) 0))
         (ob   (gpu-prog-alloc-raw-buf! prog (* 16 h-q dim 4) 0))
         (sc32 (f32->u32-bits (/ 1.0 (sqrt (exact->inexact dim))))))
    (gpu-prog-append-op!
      prog +mg-op-gqa-attn+
      (list qb kb vb ob)
      '()
      (list h-q h-kv dim kv-cap 0 0)
      (list sc32))
    (values prog qb kb vb ob)))

(def (%build-synth-moe-prog (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum))
  (let ((prog (gpu-prog-create #f 256)))
    (do ((l 0 (+ l 1))) ((>= l n-layers))
      (let ((log-b (gpu-prog-alloc-raw-buf! prog (* 16 n-experts 4) 0))
            (id-b  (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0))
            (w-b   (gpu-prog-alloc-raw-buf! prog (* 16 top-k 4) 0)))
        (gpu-prog-append-op!
          prog +mg-op-router-topk+
          (list log-b id-b w-b 0)
          '()
          (list 256 n-experts top-k 0)
          '())))
    prog))

(def zero-recompile-morph-and-org-gql-mcone-pbt-test
  (test-suite "Law 1x3x4x5x7x8 Zero-Recompile GPU Morph & Org-GQL M-Cone Metal 3 Silicon PBT"

    (test-case "ZM-1a/1b/1c: Real Metal 3 CertifiedSuper32 in-place wave_ctrl morph causes ZERO tape recompiles"
      (let-values (((prog _qb _kb _vb _ob) (%build-synth-gqa-prog 640 4 2 128)))
        (let* ((tenc (make-metal-tape-encoder prog))
               (c4   (create-c4-rewriter-stack))
               (bank (certified-super32-bank-discover! prog certificate: ArgmaxInvariantCert.)))
          (dynamic-wind
            void
            (lambda ()
              (c4-rewriter-stack-set-certified-super32! c4 tenc bank)
              (gpu-prog-set-pos! prog 512)
              ;; Check `wave_ctrl` layout (`8 + 2 * 1 = 10` words, non-aliasing `[0..7]` vs `[8..9]`).
              (check (certified-wave-ctrl-total-words 1) => 10)
              (check (u32vector-length (certified-super32-bank-wave-ctrl-u32 bank)) => 10)
              ;; Sync initial envelopes and morph across ALL 3 tiers without triggering tape invalidation!
              (let ((wc-read (make-u32vector 10 0))
                    (wcbid   (certified-super32-bank-wave-ctrl-buf-id bank)))
                ;; Initial ArgmaxInvariantCert. (`eps = 5e-4`, `z = 3.5`)
                (gpu-prog-read-u32! prog wcbid 0 wc-read 10)
                (check (u32vector-ref wc-read 6) => 1)
                (check (> (u32-bits->f32-exact (u32vector-ref wc-read 8)) 0.0) => #t)
                ;; Morph to BoundedKlCert. (`eps = 2e-2`, `z = 2.5`) -> MUST return `#f` (0 recompiles!)
                (check (certified-super32-bank-set-certificate! bank BoundedKlCert.) => #f)
                (gpu-prog-read-u32! prog wcbid 0 wc-read 10)
                (check (u32vector-ref wc-read 6) => 1)
                (check (> (u32-bits->f32-exact (u32vector-ref wc-read 8)) 0.01) => #t)
                ;; Morph to ZeroUlpExactCert. (`eps = 0.0`, `flags = 0`, `[RED-NEG-ZM-2]`) -> `#f`!
                (check (certified-super32-bank-set-certificate! bank ZeroUlpExactCert.) => #f)
                (gpu-prog-read-u32! prog wcbid 0 wc-read 10)
                (check (u32vector-ref wc-read 6) => 0)
                (check (u32vector-ref wc-read 8) => 0)
                ;; Morph back to ArgmaxInvariantCert. -> `#f` (0 recompiles across full cycle!)
                (check (certified-super32-bank-set-certificate! bank ArgmaxInvariantCert.) => #f)
                (gpu-prog-read-u32! prog wcbid 0 wc-read 10)
                (check (u32vector-ref wc-read 6) => 1)
                (check (> (u32-bits->f32-exact (u32vector-ref wc-read 8)) 0.0) => #t)))
            (lambda ()
              (c4-rewriter-stack-set-certified-super32! c4 tenc #f)
              (certified-super32-bank-free! bank)
              (gpu-prog-close! prog))))))

    (test-case "ZM-1b/1d: Real Metal 3 HolographicMoeCoRouter ctrl_buf in-place morph & C4RewriterStack sibling safety"
      (let* ((prog (%build-synth-moe-prog 2 16 4))
             (tenc (make-metal-tape-encoder prog))
             (c4   (create-c4-rewriter-stack))
             (cr   (holographic-moe-corouter-discover! prog certificate: ZeroUlpExactCert.))
             (tap  (holographic-router-tap-discover! prog)))
        (dynamic-wind
          void
          (lambda ()
            (check (holographic-moe-corouter-supported? cr) => #t)
            (check (>= (holographic-moe-corouter-ctrl-buf-id cr) 0) => #t)
            (c4-rewriter-stack-set-holographic-moe-corouter! c4 tenc cr)
            (c4-rewriter-stack-set-holographic-tap! c4 tenc tap)
            ;; Both siblings coexist cleanly on C4RewriterStack (`Theorem ZM-1d`, `[neg4]`)!
            (let ((layers (c4-rewriter-stack-active-layers c4)))
              (check (not (not (memq 'holographic-moe-corouter layers))) => #t)
              (check (not (not (memq 'holographic-router-tap layers))) => #t))
            ;; Verify GPU `ctrl_buf` updates live across `ZeroUlp -> Argmax -> BoundedKl -> ZeroUlp` + Org coords!
            (let ((c4v  (make-u32vector 4 0))
                  (cbid (holographic-moe-corouter-ctrl-buf-id cr)))
              (gpu-prog-read-u32! prog cbid 0 c4v 4)
              (check (u32vector-ref c4v 0) => 0) ; ZeroUlp -> alpha_q16 == 0 (instant GPU exit)
              (holographic-moe-corouter-set-certificate! cr BoundedKlCert.)
              (holographic-moe-corouter-upload-coords! cr '((0 . 3) (1 . 7)))
              (gpu-prog-read-u32! prog cbid 0 c4v 4)
              (check (> (u32vector-ref c4v 0) 0) => #t)
              (check (bitwise-and (u32vector-ref c4v 2) 1) => 1) ; holo_on bit set in-place!
              (holographic-moe-corouter-set-certificate! cr ZeroUlpExactCert.)
              (gpu-prog-read-u32! prog cbid 0 c4v 4)
              (check (u32vector-ref c4v 0) => 0)))
          (lambda ()
            (c4-rewriter-stack-set-holographic-tap! c4 tenc #f)
            (c4-rewriter-stack-set-holographic-moe-corouter! c4 tenc #f)
            (holographic-router-tap-free! tap)
            (holographic-moe-corouter-free! cr)
            (gpu-prog-close! prog)))))

    (test-case "OG-1a..1c & [RED-NEG-ZM-3]: Exact physical EMUU-KV span -> ISO GQL Super32 anchor_mask coverage"
      ;; Stratum-0 Anchor `[0, 120)`, background `[120, 1088)` (L1), ISO GQL needle `[1088, 1184)` (L1),
      ;; trailing background `[1184, 1500)` (L1):
      ;; Anchor blocks MUST include `0..3` (Stratum-0) AND `34, 35, 36` (full cross-boundary needle!)
      ;; while leaving background blocks `4..33` and `37..46` unpinned for BoundedKl skipping!
      (let* ((spans '(("sec-anchor"     0    120  0 l3)
                      ("sec-bg-pre"     120  1088 1 l1)
                      ("sec-propulsion" 1088 1184 1 l1)
                      ("sec-bg-post"    1184 1500 1 l1)))
             (blks  (epistemic-chat-emmu-kv-project-span-anchors
                      spans gql-anchor-ids: '("sec-propulsion"))))
        (check blks => '(0 1 2 3 34 35 36))
        ;; Every single token in `[1088, 1184)` maps to a covered block (`1088/32=34 .. 1183/32=36`)!
        (check (not (not (memv (quotient 1088 32) blks))) => #t)
        (check (not (not (memv (quotient 1152 32) blks))) => #t)
        (check (not (not (memv (quotient 1183 32) blks))) => #t)
        ;; Non-causal background blocks remain skippable (`Theorem OG-1c`)!
        (check (memv 10 blks) => #f)
        (check (memv 37 blks) => #f)))

    (test-case "OG-2a..2c & [RED-NEG-ZM-4..5]: OrgContext x ISO GQL topological antichain & cycle rejection"
      (let* ((sa (%make-synth-section "sec-a" 1 1 '() "* Thermal\nBody A"))
             (sb (%make-synth-section "sec-b" 1 2 '() "* Avionics\nBody B"))
             (sc (%make-synth-section "sec-c" 1 3 '("sec-a") "* Propulsion\nBody C"))
             (sd (%make-synth-section "sec-d" 1 4 '("sec-c") "* Synthesis\nBody D")))
        ;; 1. Pairwise-independent 2-section antichain -> 1 parallel wave!
        (let-values (((ok1 _w1 ws1) (org-gql-stratify-antichain-waves (list sa sb))))
          (check ok1 => #t)
          (check (length ws1) => 1)
          (check (map ics-org-section-slice-id (car ws1)) => '("sec-a" "sec-b")))
        ;; 2. Mixed `:AFTER:` DAG -> strictly 3 causal waves `((sec-a sec-b) (sec-c) (sec-d))` (`[RED-NEG-ZM-4]`)!
        (let-values (((ok2 _w2 ws2) (org-gql-stratify-antichain-waves (list sa sb sc sd))))
          (check ok2 => #t)
          (check (map (lambda (w) (map ics-org-section-slice-id w)) ws2)
                 => '(("sec-a" "sec-b") ("sec-c") ("sec-d"))))
        ;; 3. Cyclic `:AFTER:` (`sx -> sy -> sx`) -> fail-closed rejected (`[RED-NEG-ZM-5]`)!
        (let* ((sx (%make-synth-section "sec-x" 1 1 '("sec-y") "* X\n"))
               (sy (%make-synth-section "sec-y" 1 2 '("sec-x") "* Y\n")))
          (let-values (((ok3 why3 ws3) (org-gql-stratify-antichain-waves (list sx sy))))
            (check ok3 => #f)
            (check why3 => 'org-gql-causal-cycle-rejected)
            (check ws3 => '())))
        ;; 4. Self-loop (`sz -> sz`) -> fail-closed rejected!
        (let ((sz (%make-synth-section "sec-z" 1 1 '("sec-z") "* Z\n")))
          (let-values (((ok4 why4 _ws4) (org-gql-stratify-antichain-waves (list sz))))
            (check ok4 => #f)
            (check why4 => 'org-gql-causal-cycle-rejected)))
        ;; 5. POO/MOP `OrgGqlMconeCompiler.` constitutional contract & DAG lowering!
        (check (engine-contract-admissible? OrgGqlMconeCompiler. (list sa sb)) => #t)
        (check (.@ OrgGqlMconeCompiler. prompt-injected?) => #f)
        (check (.@ OrgGqlMconeCompiler. plan-llm-tokens) => 0)
        (let ((dag (cone-compile-spec OrgGqlMconeCompiler. (list sa sb sc))))
          (check (.@ dag valid?) => #t)
          (check (length (.@ dag fields)) => 3))))))
