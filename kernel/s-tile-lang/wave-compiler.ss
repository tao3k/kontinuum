;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified 7-Stage Proof-Carrying Super-Wave Compiler Pipeline
;;; (`kernel/s-tile-lang/wave-compiler.ss`).
;;;
;;; Mechanically certified by
;;; `dev/proofs/lean/STileLang/SuperwaveCompilerFlowSoundness.lean`
;;; (Theorems 1–5):
;;;   Stage 1: CLOS-MOP Algebraic Rewrite & Layout Involution (`algebra.ss`)
;;;            (MLA bilinear weight absorption, GDN Chunked-WY Cube lift,
;;;             RMSNorm scale absorption, `nZ(R,C) == zN(C,R)` 0-byte alias).
;;;   Stage 2: Multi-SKU CST Event-DAG Pareto Tile & Topology Search
;;;            (`npu-pareto.ss` — zero silicon board required, real CST Gantt).
;;;   Stage 3: Arbitrary-Shape Non-16 Fractal Tail-Split & 910C `uFlag` Guard
;;;            (`tail-split.ss` — decode `M=1,3,7`, MoE `M=37`, prefill `S=1000`).
;;;   Stage 4: Multi-Pool Interval-Graph SRAM Lifetime & Bank-Stagger Planning
;;;            (`sram-lifetime.ss` — reuses Prologue/Mainloop/Epilogue UB/L1/Shared
;;;             offsets and emits single-source device pointer declarations).
;;;   Stage 5: Single-Source 5-Backend CST Lowering + Constructive Linear Sync
;;;            (Ascend Bare-CCE `1 AIC : 2 AIV` + Metal / CUDA / ROCm / Vulkan).
;;;   Stage 6: Fail-Closed 7-Gate Proof-Carrying Audit + Deterministic FNV-1a
;;;            Certificate Fingerprint (`SuperWaveCertificate.`).
;;;   Stage 7: Closed-Loop Shadow-Firewall Promotion (`promote-certified-superwave-via-firewall`)
;;;            & Multi-SKU Certified Comparison Matrix (`compare-superwave-across-skus`).
;;;
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO Python, ZERO `eval`,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .o .@ .call .cc .has? object?)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        (only-in :tao3k/kontinuum/compiler/abi/c/audit
                 c-tree-validate! c-tree-audit-0ulp-clean?)
        (only-in :tao3k/kontinuum/compiler/abi/c/npu-audit
                 c-tree-audit-npu-pipe-deadlock-free?
                 c-tree-audit-npu-hygiene-clean?
                 c-tree-audit-sram-pools
                 npu-sram-pool-report-admitted?)
        "./receipt-base.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./pipe-loop.ss"
        "./target-physics.ss"
        "./pipe-gantt.ss"
        "./features/ascend/shadow-firewall.ss"
        "./pipe-session.ss"
        "./sram-lifetime.ss"
        "./tail-split.ss"
        "./features/ascend/pareto.ss"
        "./algebra.ss"
        "./superwave-ssm.ss"
        "./superwave-mla-moe.ss")

(export
  +default-superwave-backends+
  +default-superwave-npu-skus+
  synthesize-certified-superwave
  superwave-certificate->hash
  promote-certified-superwave-via-firewall
  firewall-promotion-receipt->hash
  compare-superwave-across-skus
  superwave-sku-matrix->hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +default-superwave-backends+
  (list AscendPipeTileLowering.
        MetalTileLowering.
        CudaTileLowering.
        RocmTileLowering.
        VulkanTileLowering.))

(def +default-superwave-npu-skus+
  '(ascend-910b ascend-910c tpu-v5e xdna2))

;; Pure-Scheme deterministic 32-bit FNV-1a fingerprint (zero FFI, zero randomness).
(def (%fnv1a-hex (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (h #x811c9dc5))
      (if (fx>= i n)
        (number->string (fxand h #x7fffffff) 16)
        (let* ((b  (char->integer (string-ref s i)))
               (x  (fxxor h b))
               (nx (fxand (fx* x 16777619) #x7fffffff)))
          (lp (fx+ i 1) nx))))))

(def (%resolve-algebraic-op op-raw)
  (cond
    ((object? op-raw) op-raw)
    (else
     (let ((s (npu-config-sym op-raw 'quant-mlp)))
       (case s
         ((mla mla-absorbed mla-latent-attention)      MlaLatentAttentionOp.)
         ((gdn gdn-chunk-wy ssm associative-scan)      AssociativeRecurrentScanOp.)
         ((epistemic epistemic-sparse super32)         EpistemicSparseWaveOp.)
         ((moe moe-grouped quant-mlp mlp ffn swiglu)   QuantizedFusedMlpOp.)
         (else                                         QuantizedFusedMlpOp.))))))

(def (%resolve-op-kind op-raw)
  (if (object? op-raw)
    (if (.has? op-raw op-id) (.@ op-raw op-id) 'quant-mlp)
    (let ((s (npu-config-sym op-raw 'quant-mlp)))
      (case s
        ((mla mla-absorbed mla-latent-attention)  'mla-absorbed)
        ((gdn gdn-chunk-wy ssm associative-scan)  'gdn-chunk-wy)
        ((moe moe-grouped)                        'moe-grouped)
        ((epistemic epistemic-sparse super32)     'epistemic-sparse)
        (else                                     'quant-mlp)))))

(def (%build-wave-sram-bufs (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
                            (db : :fixnum) (qdt : :symbol) (has-gpu? : :boolean))
  (let* ((bits    (quant-dtype->bits qdt))
         (a-bytes (fx* (fx* tm tk) 2))
         (b-bytes (fx* (fx* tn tk) 2))
         (q-bytes (fxmax 32 (fxquotient (fx* (fx* tn tk) bits) 8)))
         (c-bytes (fx* (fx* tm tn) 4)))
    (append
      ;; Phase [0, 1]: Prologue quant unpack in UB (dies before Epilogue [4, 5]!)
      (list (make-checked-sram-live-buf 'ub_prologue_q  'ub (if (fx< bits 16) q-bytes (fxmin 16384 a-bytes)) 0 1 double-buffer: db)
            (make-checked-sram-live-buf 'ub_prologue_w  'ub b-bytes 0 1 double-buffer: db))
      ;; Phase [1, 3]: Mainloop L1 / L0A / L0B / L0C
      (list (make-checked-sram-live-buf 'l1_a           'l1  a-bytes 1 3 double-buffer: db)
            (make-checked-sram-live-buf 'l1_b           'l1  b-bytes 1 3 double-buffer: db)
            (make-checked-sram-live-buf 'l0a_buf        'l0a a-bytes 1 3 double-buffer: db)
            (make-checked-sram-live-buf 'l0b_buf        'l0b b-bytes 1 3 double-buffer: db)
            (make-checked-sram-live-buf 'l0c_acc        'l0c c-bytes 1 4 double-buffer: 1))
      ;; Phase [4, 5]: In-place Epilogue UB (reuses Prologue UB offsets!)
      (list (make-checked-sram-live-buf 'ub_epilogue_o  'ub c-bytes 4 5 double-buffer: db))
      ;; Cross-phase GPU shared memory arena (Prologue [0,1] reused by Epilogue [2,3])
      (if has-gpu?
        (list (make-checked-sram-live-buf 'smem_stage_a 'shared 8192 0 1 double-buffer: 1)
              (make-checked-sram-live-buf 'smem_stage_o 'shared 8192 2 3 double-buffer: 1))
        '()))))

(def (%emit-and-audit-backend L op-kind m n k tm tn tk has-tail?
                              n-kv-blocks d-lat n-experts physics)
  (let* ((bid    (.@ L backend-id))
         (npu?   (eq? (.@ L execution-model) 'npu-bulk-pipe))
         (ast    (cond
                   ;; On Ascend NPU: emit real bare-CCE specialized super-wave OR tail-split GEMM
                   ((and npu? (not has-tail?) (eq? op-kind 'mla-absorbed))
                    (emit-npu-mla-absorbed-superwave-ast L 'kont_cert_mla_npu n-kv-blocks 32 64 d-lat))
                   ((and npu? (not has-tail?) (eq? op-kind 'gdn-chunk-wy))
                    (emit-npu-gdn-chunk-wy-superwave-ast L 'kont_cert_gdn_npu 2 16 64))
                   ((and npu? (not has-tail?) (eq? op-kind 'moe-grouped))
                    (emit-npu-moe-grouped-cube-superwave-ast L 'kont_cert_moe_npu n-experts 32 64 64))
                   (npu?
                    (emit-tail-split-gemm-kernel-ast L 'kont_cert_tail_npu m n k tm tn tk))
                   ;; On GPU SIMT (Metal/CUDA/ROCm/Vulkan): emit matching portable 5-backend kernel
                   ((eq? op-kind 'mla-absorbed)
                    (emit-mla-absorbed-score-ast L))
                   ((eq? op-kind 'gdn-chunk-wy)
                    (emit-fused-splitqg-norm-rope-ast L))
                   ((eq? op-kind 'moe-grouped)
                    (emit-moe-router-topk-0ulp-ast L))
                   (else
                    (emit-tail-split-gemm-kernel-ast L 'kont_cert_tail_simt m n k tm tn tk))))
         (cst    (tile-kernel-ast->c-tree bid ast))
         (v-ok?  (c-tree-validate! cst))
         (u-ok?  (c-tree-audit-0ulp-clean? cst))
         (p-ok?  (if npu? (c-tree-audit-npu-pipe-deadlock-free? cst forbid-pipe-all?: #t) #t))
         (h-ok?  (if npu? (c-tree-audit-npu-hygiene-clean? cst) #t))
         (s-ok?  (if npu?
                   (npu-sram-pool-report-admitted?
                     (c-tree-audit-sram-pools cst
                       pool-budgets: (.@ physics sram-pools-bytes)
                       double-buffer: 1))
                   #t))
         (src    (c-tree->string cst)))
    (.o backend-id:           bid
        npu-bulk-pipe?:       npu?
        cst-valid?:           v-ok?
        zero-ulp-clean?:      u-ok?
        npu-pipe-safe?:       p-ok?
        npu-hygiene-clean?:   h-ok?
        npu-sram-audit-ok?:   s-ok?
        all-ok?:              (and v-ok? u-ok? p-ok? h-ok? s-ok?)
        rendered-bytes:       (string-length src)
        cst:                  cst)))

;; Execute the unified 7-stage Proof-Carrying Super-Wave Compiler Pipeline.
(def (synthesize-certified-superwave spec)
  (if (not (npu-config-obj? spec))
    (.cc ReceiptBase.
         receipt-kind: 'superwave-certificate
         admitted?:    #f
         reason:       'invalid-superwave-spec)
    (let* ((op-raw   (npu-config-get spec "op" 'op 'quant-mlp))
           (op-obj   (%resolve-algebraic-op op-raw))
           (op-kind  (%resolve-op-kind op-raw))
           (m0       (npu-config-get spec "m_dim" 'm-dim 128))
           (n0       (npu-config-get spec "n_dim" 'n-dim 128))
           (k0       (npu-config-get spec "k_dim" 'k-dim 256))
           (qdt      (npu-config-sym (npu-config-get spec "quant_dtype" 'quant-dtype 'q4_0) 'q4_0))
           (epi-raw  (npu-config-get spec "epilogue_vec" 'epilogue-vec 'silu-vrec-nr))
           (epi-vec  (if (or (eq? epi-raw #f) (eq? epi-raw 'none))
                       #f
                       (npu-config-sym epi-raw 'silu-vrec-nr)))
           (prof-raw (npu-config-get spec "npu_profile" 'npu-profile 'ascend-910c))
           (phys-ov  (npu-config-get spec "physics_override" 'physics-override #f))
           (physics  (with-catch
                       (lambda (_e) #f)
                       (lambda ()
                         (if (object? prof-raw)
                           (if phys-ov (resolve-npu-physics prof-raw phys-ov) prof-raw)
                           (resolve-npu-physics prof-raw phys-ov)))))
           (backends (npu-config-get spec "backends" 'backends +default-superwave-backends+))
           (tiles    (npu-config-get spec "candidate_tiles" 'candidate-tiles +default-npu-pareto-tile-lattice+))
           (n-kv     (npu-config-get spec "n_kv_blocks" 'n-kv-blocks 2))
           (d-lat    (npu-config-get spec "d_latent" 'd-latent 64))
           (d-full   (npu-config-get spec "d_full_kv" 'd-full-kv 256))
           (n-exp    (npu-config-get spec "n_experts" 'n-experts 8)))
      (if (not (and (object? physics)
                    (fixnum? m0) (fx>= m0 1)
                    (fixnum? n0) (fx>= n0 1)
                    (fixnum? k0) (fx>= k0 1)
                    (list? backends) (pair? backends)))
        (.cc ReceiptBase.
             receipt-kind: 'superwave-certificate
             admitted?:    #f
             reason:       'malformed-superwave-parameters)
        (let* ((prof-id   (.@ physics profile-id))
               ;; Stage 1: CLOS-MOP Algebraic Rewrite & Layout Involution
               (alg-rcpt  (resolve-algebraic-rewrite/cached op-obj AscendPipeTileLowering. physics))
               (lay-rcpt  (resolve-layout-transition/cached FractalNZLayout. FractalZNLayout. AscendPipeTileLowering.))
               (l1-alias  (make-l1-nz-zn-alias 64 64 2))
               (alg-ok?   (and (.@ alg-rcpt admitted?)
                               (.@ lay-rcpt admitted?)
                               (.@ l1-alias admitted?)))
               ;; Stage 2: Multi-SKU CST Event-DAG Pareto Search
               (pareto    (auto-tune-npu-tile-schedule
                            (.o m-dim: m0 n-dim: n0 k-dim: k0
                                quant-dtype: qdt
                                epilogue-vec: epi-vec
                                candidate-tiles: tiles
                                microarch-exact?: #t)
                            physics: physics))
               (win       (.@ pareto winner))
               (win-tm    (if win (.@ win tm) 32))
               (win-tn    (if win (.@ win tn) 64))
               (win-tk    (if win (.@ win tk) 64))
               (win-db    (if win (.@ win double-buffer) 2))
               (win-dis   (if win (.@ win disaggregated?) #t))
               (win-us    (if win (.@ win wave-total-us) 0.0))
               (wbub-us   (if win (.@ win exposed-wait-bubble-us) 0.0))
               ;; Critical-path dominant-pipe bubble `100 - max_p util(p)` in `[0, 100]` (Thm 57).
               (wbub-pct  (cond
                            ((and win (.has? win pipe-utilizations) (pair? (.@ win pipe-utilizations)))
                             (let ((dom (let lp ((us (.@ win pipe-utilizations)) (m 0.0))
                                          (if (null? us) m
                                            (lp (cdr us) (flmax m (exact->inexact (cdar us))))))))
                               (npu-round-3 (flmax 0.0 (flmin 100.0 (fl- 100.0 dom))))))
                            ((and win (fl> (exact->inexact (.@ win tile-total-us)) 0.0))
                             (npu-round-3 (flmin 100.0 (fl* 100.0 (fl/ (exact->inexact wbub-us)
                                                                       (exact->inexact (.@ win tile-total-us)))))))
                            (else 0.0)))
               ;; Stage 3: Arbitrary-Shape Non-16 Tail-Split + 910C uFlag Guard
               (tsplit    (plan-gemm-tail-split m0 n0 k0 win-tm win-tn win-tk))
               (has-t?    (.@ tsplit has-any-tail?))
               (tail-ok?  (and (.@ tsplit admitted?)
                               (.@ tsplit zero-pad-0ulp-exact?)))
               ;; Stage 4: Multi-Pool Interval-Graph SRAM Lifetime Planning
               (has-gpu?  (pair? (filter (lambda (b) (not (eq? (.@ b execution-model) 'npu-bulk-pipe))) backends)))
               (sram-caps (append
                            (map (lambda (p)
                                   (if (eq? (car p) 'ub)
                                     (cons 'ub (fxmin (cdr p) +npu-ub-static-hang-cap-bytes+))
                                     p))
                                 (.@ physics sram-pools-bytes))
                            '((shared . 32768))))
               (sram-plan (plan-sram-lifetimes
                            (%build-wave-sram-bufs win-tm win-tn win-tk win-db qdt has-gpu?)
                            pool-caps: sram-caps))
               (sram-ok?  (sram-lifetime-plan-valid? sram-plan))
               (sram-dcls (if sram-ok?
                            (emit-sram-lifetime-decls sram-plan lowering: MetalTileLowering.)
                            '()))
               ;; Stage 5: Single-Source Multi-Backend CST Emission & Audit
               (b-audits  (map (lambda (L)
                                 (%emit-and-audit-backend
                                   L op-kind m0 n0 k0 win-tm win-tn win-tk has-t?
                                   n-kv d-lat n-exp physics))
                               backends))
               (cst-v-ok? (let lp ((xs b-audits))
                            (if (null? xs) #t (and (.@ (car xs) cst-valid?) (lp (cdr xs))))))
               (cst-u-ok? (let lp ((xs b-audits))
                            (if (null? xs) #t (and (.@ (car xs) zero-ulp-clean?) (lp (cdr xs))))))
               (pipe-ok?  (let lp ((xs b-audits))
                            (if (null? xs) #t (and (.@ (car xs) npu-pipe-safe?) (lp (cdr xs))))))
               (hyg-ok?   (let lp ((xs b-audits))
                            (if (null? xs) #t (and (.@ (car xs) npu-hygiene-clean?) (lp (cdr xs))))))
               ;; Stage 6: Fail-Closed 7-Gate Verdict (Exact mirror of Lean 4 Theorem 1)
               (gates     (.o algebra-0ulp-ok?:       alg-ok?
                              tail-split-uflag-safe?: tail-ok?
                              sram-lifetime-valid?:   sram-ok?
                              cst-valid-all-backends?: cst-v-ok?
                              cst-0ulp-all-backends?:  cst-u-ok?
                              npu-pipe-deadlock-free?: pipe-ok?
                              npu-hygiene-clean?:      hyg-ok?))
               (all-ok?   (and (.@ pareto admitted?)
                               alg-ok? tail-ok? sram-ok?
                               cst-v-ok? cst-u-ok? pipe-ok? hyg-ok?))
               (why       (cond
                            (all-ok? 'certified-all-7-gates)
                            ((not (.@ pareto admitted?)) 'pareto-no-admissible-tile)
                            ((not alg-ok?)   'algebraic-0ulp-gate-failed)
                            ((not tail-ok?)  'tail-split-gate-failed)
                            ((not sram-ok?)  'sram-lifetime-gate-failed)
                            ((not cst-v-ok?) 'cst-validation-gate-failed)
                            ((not cst-u-ok?) 'cst-0ulp-gate-failed)
                            ((not pipe-ok?)  'npu-pipe-deadlock-gate-failed)
                            (else            'npu-hygiene-gate-failed)))
               (hbm-red   (case op-kind
                            ((mla-absorbed) (npu-round-3 (fl/ (exact->inexact d-full)
                                                              (exact->inexact (fxmax 1 d-lat)))))
                            ((gdn-chunk-wy) 3.0)
                            ((moe-grouped)  1.8)
                            (else           (if (fx< (quant-dtype->bits qdt) 16)
                                              (npu-round-3 (fl/ 16.0 (exact->inexact (quant-dtype->bits qdt))))
                                              1.0))))
               (fp-str    (string-append
                            (symbol->string op-kind) "|"
                            (symbol->string prof-id) "|"
                            (number->string m0) "x" (number->string n0) "x" (number->string k0) "|"
                            (number->string win-tm) "x" (number->string win-tn) "x" (number->string win-tk) "|"
                            "db" (number->string win-db) "|"
                            (number->string (.@ sram-plan total-peak-bytes)) "|"
                            (if all-ok? "CERT" "REJ")))
               (cert-fp   (%fnv1a-hex fp-str)))
          (.cc ReceiptBase.
               receipt-kind:              'superwave-certificate
               admitted?:                 all-ok?
               reason:                    why
               op-kind:                   op-kind
               profile-id:                prof-id
               quant-dtype:               qdt
               m-dim:                     m0
               n-dim:                     n0
               k-dim:                     k0
               winner-tile:               (list win-tm win-tn win-tk)
               winner-double-buffer:      win-db
               winner-disaggregated?:     win-dis
               wave-total-us:             win-us
               wait-bubble-pct:           wbub-pct
               hbm-reduction-x:           hbm-red
               mac-efficiency-pct:        (.@ tsplit mac-efficiency-pct)
               has-non16-tail?:           has-t?
               uflag-disable-required?:   (.@ tsplit uflag-disable-required?)
               sram-static-bytes:         (.@ sram-plan total-static-bytes)
               sram-peak-bytes:           (.@ sram-plan total-peak-bytes)
               sram-saved-bytes:          (.@ sram-plan total-saved-bytes)
               sram-compression-ratio:    (.@ sram-plan compression-ratio)
               sram-decl-count:           (length sram-dcls)
               backends-certified-count:  (length (filter (lambda (b) (.@ b all-ok?)) b-audits))
               backends-total-count:      (length b-audits)
               certificate-fingerprint:   cert-fp
               seven-gates:               gates
               algebra-receipt:           alg-rcpt
               layout-receipt:            lay-rcpt
               pareto-receipt:            pareto
               tail-split-receipt:        tsplit
               sram-lifetime-receipt:     sram-plan
               backend-audits:            b-audits))))))

;; Exact Scheme mirror of Lean 4 Theorem 2 (`promoteSuperwaveViaFirewall`):
;; Fail-closed silicon promotion requiring BOTH 7-gate compile-time certificate
;; AND live 4-arm ABBA drift-cancelled silicon gate AND clean knowledge ledger.
(def (promote-certified-superwave-via-firewall
       cert abba-spec
       knowledge-ledger: (ledger '())
       regime: (regime 'general))
  (let* ((cert-ok?   (and (object? cert) (.@ cert admitted?)))
         (op-kind    (if (and (object? cert) (.has? cert op-kind)) (.@ cert op-kind) 'unknown))
         (cert-fp    (if (and (object? cert) (.has? cert certificate-fingerprint))
                       (.@ cert certificate-fingerprint)
                       "invalid"))
         (abba-rcpt  (evaluate-npu-abba-gate abba-spec))
         (abba-ok?   (.@ abba-rcpt admitted?))
         (blocked?   (npu-knowledge-ledger-blocked? ledger op-kind regime))
         (promoted?  (and cert-ok? abba-ok? (not blocked?)))
         (why        (cond
                       (promoted?       'promoted-certified-silicon)
                       ((not cert-ok?)  'certificate-not-admitted)
                       ((not abba-ok?)  'abba-gate-rejected)
                       (else            'knowledge-ledger-blocked))))
    (.cc ReceiptBase.
         receipt-kind:            'superwave-firewall-promotion
         admitted?:               promoted?
         reason:                  why
         op-kind:                 op-kind
         certificate-fingerprint: cert-fp
         certificate-admitted?:   cert-ok?
         abba-gate-admitted?:     abba-ok?
         abba-speedup:            (.@ abba-rcpt speedup)
         ledger-blocked?:         blocked?
         abba-receipt:            abba-rcpt)))

;; Multi-SKU certified comparison matrix: compiles the SAME algebraic Super-Wave
;; across multiple accelerator SKUs in ONE deterministic call.
(def (compare-superwave-across-skus
       spec
       skus: (skus : :list := +default-superwave-npu-skus+))
  (let* ((op-raw   (npu-config-get spec "op" 'op 'quant-mlp))
         (m0       (npu-config-get spec "m_dim" 'm-dim 128))
         (n0       (npu-config-get spec "n_dim" 'n-dim 128))
         (k0       (npu-config-get spec "k_dim" 'k-dim 256))
         (qdt      (npu-config-sym (npu-config-get spec "quant_dtype" 'quant-dtype 'q4_0) 'q4_0))
         (epi      (npu-config-get spec "epilogue_vec" 'epilogue-vec 'silu-vrec-nr))
         (bks      (npu-config-get spec "backends" 'backends +default-superwave-backends+))
         (certs    (map (lambda (sku)
                          (synthesize-certified-superwave
                            (.o op: op-raw m-dim: m0 n-dim: n0 k-dim: k0
                                quant-dtype: qdt epilogue-vec: epi
                                npu-profile: sku backends: bks)))
                        skus))
         (all-ok?  (let lp ((cs certs))
                     (if (null? cs) #t (and (.@ (car cs) admitted?) (lp (cdr cs))))))
         (fastest  (let lp ((cs certs) (best #f))
                     (if (null? cs)
                       best
                       (let ((c (car cs)))
                         (if (and (.@ c admitted?)
                                  (or (not best)
                                      (fl< (exact->inexact (.@ c wave-total-us))
                                           (exact->inexact (.@ best wave-total-us)))))
                           (lp (cdr cs) c)
                           (lp (cdr cs) best)))))))
    (.cc ReceiptBase.
         receipt-kind:        'superwave-sku-matrix
         admitted?:           all-ok?
         reason:              (if all-ok? 'all-skus-certified 'partial-sku-rejection)
         op-kind:             (%resolve-op-kind op-raw)
         sku-count:           (length certs)
         certified-sku-count: (length (filter (lambda (c) (.@ c admitted?)) certs))
         fastest-sku:         (and fastest (.@ fastest profile-id))
         fastest-wave-us:     (if fastest (.@ fastest wave-total-us) 0.0)
         sku-certificates:    certs)))

(def (superwave-certificate->hash cert)
  (let ((g (.@ cert seven-gates)))
    (hash ("admitted"                 (.@ cert admitted?))
          ("reason"                   (symbol->string (.@ cert reason)))
          ("op_kind"                  (symbol->string (.@ cert op-kind)))
          ("profile_id"               (symbol->string (.@ cert profile-id)))
          ("quant_dtype"              (symbol->string (.@ cert quant-dtype)))
          ("m_dim"                    (.@ cert m-dim))
          ("n_dim"                    (.@ cert n-dim))
          ("k_dim"                    (.@ cert k-dim))
          ("winner_tile"              (.@ cert winner-tile))
          ("winner_double_buffer"     (.@ cert winner-double-buffer))
          ("winner_disaggregated"     (.@ cert winner-disaggregated?))
          ("wave_total_us"            (.@ cert wave-total-us))
          ("wait_bubble_pct"          (.@ cert wait-bubble-pct))
          ("hbm_reduction_x"          (.@ cert hbm-reduction-x))
          ("mac_efficiency_pct"       (.@ cert mac-efficiency-pct))
          ("has_non16_tail"           (.@ cert has-non16-tail?))
          ("uflag_disable_required"   (.@ cert uflag-disable-required?))
          ("sram_static_bytes"        (.@ cert sram-static-bytes))
          ("sram_peak_bytes"          (.@ cert sram-peak-bytes))
          ("sram_saved_bytes"         (.@ cert sram-saved-bytes))
          ("sram_compression_ratio"   (.@ cert sram-compression-ratio))
          ("backends_certified_count" (.@ cert backends-certified-count))
          ("backends_total_count"     (.@ cert backends-total-count))
          ("certificate_fingerprint"  (.@ cert certificate-fingerprint))
          ("seven_gates"
           (hash ("algebra_0ulp_ok"         (.@ g algebra-0ulp-ok?))
                 ("tail_split_uflag_safe"   (.@ g tail-split-uflag-safe?))
                 ("sram_lifetime_valid"     (.@ g sram-lifetime-valid?))
                 ("cst_valid_all_backends"  (.@ g cst-valid-all-backends?))
                 ("cst_0ulp_all_backends"   (.@ g cst-0ulp-all-backends?))
                 ("npu_pipe_deadlock_free"  (.@ g npu-pipe-deadlock-free?))
                 ("npu_hygiene_clean"       (.@ g npu-hygiene-clean?)))))))

(def (firewall-promotion-receipt->hash rcpt)
  (hash ("admitted"                (.@ rcpt admitted?))
        ("reason"                  (symbol->string (.@ rcpt reason)))
        ("op_kind"                 (symbol->string (.@ rcpt op-kind)))
        ("certificate_fingerprint" (.@ rcpt certificate-fingerprint))
        ("certificate_admitted"    (.@ rcpt certificate-admitted?))
        ("abba_gate_admitted"      (.@ rcpt abba-gate-admitted?))
        ("abba_speedup"            (.@ rcpt abba-speedup))
        ("ledger_blocked"          (.@ rcpt ledger-blocked?))))

(def (superwave-sku-matrix->hash mat)
  (hash ("admitted"            (.@ mat admitted?))
        ("reason"              (symbol->string (.@ mat reason)))
        ("op_kind"             (symbol->string (.@ mat op-kind)))
        ("sku_count"           (.@ mat sku-count))
        ("certified_sku_count" (.@ mat certified-sku-count))
        ("fastest_sku"         (and (.@ mat fastest-sku) (symbol->string (.@ mat fastest-sku))))
        ("fastest_wave_us"     (.@ mat fastest-wave-us))
        ("sku_certificates"    (map superwave-certificate->hash (.@ mat sku-certificates)))))
