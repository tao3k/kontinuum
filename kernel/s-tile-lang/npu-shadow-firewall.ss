;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NPU Shadow Firewall, Zero-Byte Fractal Layout Equivalence, 4-Arm ABBA
;;; Drift-Cancelled Timing Gate & Condition-Scoped Hardware Knowledge Ledger
;;; (`kernel/s-tile-lang/npu-shadow-firewall.ss`).
;;;
;;; Pure Gerbil Scheme + `:clan/poo` (`ReceiptBase.`), exposed uniformly via
;;; `STileLang.` (`kernel/s-tile-lang/objects.ss`).
;;; ZERO Python, ZERO C/FFI, ZERO raw mutex, ZERO `Any`, ZERO `eval`.

(import (only-in :clan/poo/object .@ .cc .call object? force-object)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        :tao3k/kontinuum/compiler/abi/c/audit
        "./receipt-base.ss"
        "./lowering.ss"
        "./pipe-loop.ss"
        "./npu-physics.ss"
        "./pipe-gantt.ss")

(export
  npu-fractal-nz-offset
  npu-fractal-zn-offset
  npu-fractal-nz-zn-transpose-invariant?
  evaluate-npu-abba-gate
  npu-abba-receipt->hash
  resolve-npu-knowledge-ledger
  npu-knowledge-ledger-blocked?
  admit-npu-shadow-candidate
  npu-shadow-firewall-receipt->hash)

;; ---------------------------------------------------------------------------
;; 1. Zero-Byte Bitwise Fractal Layout Equivalence: nZ(R, C) == zN(C, R)
;; ---------------------------------------------------------------------------

(def (npu-fractal-nz-offset (r : :fixnum) (c : :fixnum) (rows : :fixnum)) => :fixnum
  (let ((r1 (fxquotient r 16))
        (r0 (fxmodulo r 16))
        (c1 (fxquotient c 16))
        (c0 (fxmodulo c 16))
        (rblocks (fxquotient rows 16)))
    (fx+ (fx* (fx+ (fx* c1 rblocks) r1) 256)
         (fx+ (fx* 16 r0) c0))))

(def (npu-fractal-zn-offset (rp : :fixnum) (cp : :fixnum) (rows-orig : :fixnum)) => :fixnum
  (let ((rp1 (fxquotient rp 16))
        (rp0 (fxmodulo rp 16))
        (cp1 (fxquotient cp 16))
        (cp0 (fxmodulo cp 16))
        (rblocks (fxquotient rows-orig 16)))
    (fx+ (fx* (fx+ (fx* rp1 rblocks) cp1) 256)
         (fx+ (fx* 16 cp0) rp0))))

(def (npu-fractal-nz-zn-transpose-invariant? (rows : :fixnum) (cols : :fixnum)) => :boolean
  (if (not (and (fx> rows 0) (fx> cols 0)
                (fx= (fxmodulo rows 16) 0)
                (fx= (fxmodulo cols 16) 0)))
    #f
    (let ((samples (list (cons 0 0)
                         (cons 0 (fx- cols 1))
                         (cons (fx- rows 1) 0)
                         (cons (fx- rows 1) (fx- cols 1))
                         (cons (fxquotient rows 2) (fxquotient cols 2))
                         (cons (fxmodulo 7 rows) (fxmodulo 13 cols)))))
      (let lp ((ps samples))
        (if (null? ps)
          #t
          (let ((r (caar ps)) (c (cdar ps)))
            (if (fx= (npu-fractal-nz-offset r c rows)
                     (npu-fractal-zn-offset c r rows))
              (lp (cdr ps))
              #f)))))))

;; ---------------------------------------------------------------------------
;; 2. Drift-Cancelled 4-Arm ABBA (`steady6_med`) & Clean L2 Eviction Gate
;; ---------------------------------------------------------------------------

(def (%insert-sorted-fl (x : :flonum) (xs : :list))
  (if (or (null? xs) (<= x (car xs)))
    (cons x xs)
    (cons (car xs) (%insert-sorted-fl x (cdr xs)))))

(def (%sort-fl (xs : :list))
  (let lp ((rem xs) (acc '()))
    (if (null? rem) acc (lp (cdr rem) (%insert-sorted-fl (car rem) acc)))))

(def (%median-fl (xs : :list)) => :flonum
  (:- (if (null? xs)
        0.0
        (let* ((s (list->vector (%sort-fl xs)))
               (n (vector-length s))
               (m (fxquotient n 2)))
          (if (fx= (fxmodulo n 2) 1)
            (vector-ref s m)
            (/ (+ (vector-ref s (fx- m 1)) (vector-ref s m)) 2.0))))
      :flonum))

(def (%take-n (xs : :list) (k : :fixnum))
  (let lp ((rem xs) (n k) (acc '()))
    (if (or (null? rem) (fx<= n 0))
      (reverse acc)
      (lp (cdr rem) (fx- n 1) (cons (car rem) acc)))))

(def (%drop-n (xs : :list) (k : :fixnum))
  (let lp ((rem xs) (n k))
    (if (or (null? rem) (fx<= n 0)) rem (lp (cdr rem) (fx- n 1)))))

(def (%arm->fl-list raw)
  (cond
    ((real? raw) (if (and (finite? raw) (> raw 0.0)) (list (exact->inexact raw)) '()))
    ((list? raw)
     (let lp ((xs raw) (acc '()))
       (if (null? xs)
         (reverse acc)
         (let ((v (car xs)))
           (if (and (real? v) (finite? v) (> v 0.0))
             (lp (cdr xs) (cons (exact->inexact v) acc))
             '())))))
    (else '())))

(def (%summarize-arm (vals : :list) (skip-cold : :fixnum))
  (let* ((work   (if (fx> (length vals) skip-cold) (%drop-n vals skip-cold) vals))
         (first6 (%take-n work 6))
         (tail   (%drop-n work 6))
         (s6     (%median-fl first6))
         (tmed   (if (pair? tail) (%median-fl tail) s6))
         (droop? (and (pair? tail) (> s6 0.0) (> tmed (* s6 1.15)))))
    (values s6 droop?)))

(def (evaluate-npu-abba-gate spec)
  (let* ((a1-xs  (%arm->fl-list (npu-config-get spec "a1" 'a1 '())))
         (b1-xs  (%arm->fl-list (npu-config-get spec "b1" 'b1 '())))
         (b2-xs  (%arm->fl-list (npu-config-get spec "b2" 'b2 '())))
         (a2-xs  (%arm->fl-list (npu-config-get spec "a2" 'a2 '())))
         (skip-c (let ((v (npu-config-get spec "skip_cold" 'skip-cold 0)))
                   (if (and (fixnum? v) (fx>= v 0)) v 0)))
         (min-sp (exact->inexact (npu-config-get spec "min_speedup" 'min-speedup 1.0)))
         (max-dr (exact->inexact (npu-config-get spec "max_drift_pct" 'max-drift-pct 15.0)))
         (max-mc (let ((v (npu-config-get spec "max_aclrt_memcpy" 'max-aclrt-memcpy 5)))
                   (if (fixnum? v) v 5)))
         (mc-cnt (let ((v (npu-config-get spec "aclrt_memcpy_count" 'aclrt-memcpy-count 0)))
                   (if (fixnum? v) v 0)))
         (req-l2 (let ((v (npu-config-get spec "require_clean_l2_eviction" 'require-clean-l2-eviction? #f)))
                   (eq? v #t)))
         (l2-mib (let ((v (npu-config-get spec "clean_l2_eviction_mib" 'clean-l2-eviction-mib 192)))
                   (if (fixnum? v) v 0))))
    (if (or (null? a1-xs) (null? b1-xs) (null? b2-xs) (null? a2-xs))
      (.cc ReceiptBase.
           receipt-kind:       'npu-abba-gate
           admitted?:          #f
           reason:             'abba-missing-or-invalid-arm-samples
           a-avg-us:           0.0
           b-avg-us:           0.0
           speedup:            0.0
           drift-a-pct:        0.0
           drift-b-pct:        0.0
           dvfs-droop?:        #f
           aclrt-memcpy-count: mc-cnt
           clean-l2-evict-mib: l2-mib)
      (let-values (((sa1 da1) (%summarize-arm a1-xs skip-c))
                   ((sb1 db1) (%summarize-arm b1-xs skip-c))
                   ((sb2 db2) (%summarize-arm b2-xs skip-c))
                   ((sa2 da2) (%summarize-arm a2-xs skip-c)))
        (let* ((aa     (/ (+ sa1 sa2) 2.0))
               (bb     (/ (+ sb1 sb2) 2.0))
               (sp     (if (> bb 0.0) (/ aa bb) 0.0))
               (dr-a   (if (> aa 0.0) (* (/ (abs (- sa1 sa2)) aa) 100.0) 100.0))
               (dr-b   (if (> bb 0.0) (* (/ (abs (- sb1 sb2)) bb) 100.0) 100.0))
               (droop? (or da1 db1 db2 da2))
               (l2-ok? (or (not req-l2) (fx>= l2-mib 192)))
               (mc-ok? (and (fx>= mc-cnt 0) (fx<= mc-cnt max-mc)))
               (dr-ok? (and (<= dr-a max-dr) (<= dr-b max-dr)))
               (sp-ok? (and (>= sp 0.98) (>= sp min-sp)))
               (adm?   (and l2-ok? mc-ok? dr-ok? sp-ok?))
               (rsn    (cond (adm?       'admitted)
                             ((not l2-ok?) 'abba-dirty-or-insufficient-l2-eviction)
                             ((not mc-ok?) 'abba-hotpath-aclrt-memcpy-exceeded)
                             ((not dr-ok?) 'abba-thermal-drift-exceeded)
                             (else         'abba-speedup-regression))))
          (.cc ReceiptBase.
               receipt-kind:       'npu-abba-gate
               admitted?:          adm?
               reason:             rsn
               a-avg-us:           (npu-round-3 aa)
               b-avg-us:           (npu-round-3 bb)
               speedup:            (npu-round-3 sp)
               drift-a-pct:        (npu-round-3 dr-a)
               drift-b-pct:        (npu-round-3 dr-b)
               dvfs-droop?:        droop?
               aclrt-memcpy-count: mc-cnt
               clean-l2-evict-mib: l2-mib))))))

(def (npu-abba-receipt->hash rcpt)
  (let ((h (.call rcpt .to-hash)))
    (hash-put! h "a_avg_us"           (.@ rcpt a-avg-us))
    (hash-put! h "b_avg_us"           (.@ rcpt b-avg-us))
    (hash-put! h "speedup"            (.@ rcpt speedup))
    (hash-put! h "drift_a_pct"        (.@ rcpt drift-a-pct))
    (hash-put! h "drift_b_pct"        (.@ rcpt drift-b-pct))
    (hash-put! h "dvfs_droop"         (.@ rcpt dvfs-droop?))
    (hash-put! h "aclrt_memcpy_count" (.@ rcpt aclrt-memcpy-count))
    (hash-put! h "clean_l2_evict_mib" (.@ rcpt clean-l2-evict-mib))
    h))

;; ---------------------------------------------------------------------------
;; 3. Condition-Scoped Append-Only Belief-Revisable Hardware Knowledge Ledger
;; ---------------------------------------------------------------------------

(def (%ledger-field rec (ks : :string) (sym : :symbol) (defv #f))
  (cond
    ((hash-table? rec)
     (cond ((hash-key? rec ks) (hash-get rec ks))
           ((hash-key? rec sym) (hash-get rec sym))
           (else defv)))
    ((object? rec) (npu-config-get rec ks sym defv))
    ((list? rec)
     (let ((p1 (assoc ks rec)))
       (if p1 (cdr p1)
           (let ((p2 (assq sym rec))) (if p2 (cdr p2) defv)))))
    (else defv)))

(def (%as-sym-lower v)
  (cond
    ((symbol? v) (string->symbol (string-downcase (symbol->string v))))
    ((string? v) (string->symbol (string-downcase v)))
    (else #f)))

(def (resolve-npu-knowledge-ledger (entries : :list))
  (let ((superseded (make-hash-table)))
    (for-each
      (lambda (e)
        (let ((sup (%ledger-field e "supersedes_id" 'supersedes-id #f)))
          (when (and (string? sup) (fx> (string-length sup) 0))
            (hash-put! superseded sup #t))))
      entries)
    (let lp ((xs entries) (heads '()))
      (if (null? xs)
        (reverse heads)
        (let* ((e   (car xs))
               (eid (%ledger-field e "id" 'id "")))
          (if (and (string? eid) (hash-key? superseded eid))
            (lp (cdr xs) heads)
            (lp (cdr xs) (cons e heads))))))))

(def (npu-knowledge-ledger-blocked? (entries : :list) op-id (regime 'general)) => :boolean
  (if (let ((heads  (resolve-npu-knowledge-ledger entries))
            (op-sym (%as-sym-lower op-id))
            (rg-sym (%as-sym-lower regime)))
        (let lp ((hs heads))
          (if (null? hs)
            #f
            (let* ((e    (car hs))
                   (e-st (%as-sym-lower (%ledger-field e "status" 'status 'active)))
                   (e-op (%as-sym-lower (%ledger-field e "operator" 'operator '*)))
                   (e-rg (%as-sym-lower (%ledger-field e "regime" 'regime 'general))))
              (if (and (or (eq? e-st 'active) (eq? e-st 'narrowed))
                       (or (eq? e-op '*) (eq? e-op op-sym))
                       (or (eq? e-rg 'general) (eq? e-rg '*) (eq? e-rg rg-sym)))
                #t
                (lp (cdr hs)))))))
    #t
    #f))

;; ---------------------------------------------------------------------------
;; 4. Unified Fail-Closed NPU Shadow Firewall Gate for `tile-catalog`
;; ---------------------------------------------------------------------------

(def (%npu-plat-sym? sym) => :boolean
  (if (and (symbol? sym)
           (let ((s (symbol->string sym)))
             (or (memq sym '(ascend-discrete-cube discrete-cube ascend-910b ascend-910c tpu-v5e xdna2))
                 (and (fx>= (string-length s) 7) (string=? (substring s 0 7) "ascend-"))
                 (and (fx>= (string-length s) 4) (string=? (substring s 0 4) "npu-"))
                 (and (fx>= (string-length s) 4) (string=? (substring s 0 4) "tpu-"))
                 (and (fx>= (string-length s) 4) (string=? (substring s 0 4) "xdna")))))
    #t
    #f))

(def (%resolve-sku-from-platform plat-sym fallback)
  (case plat-sym
    ((ascend-910c)                        Ascend910CPhysics.)
    ((tpu-v5e)                            TpuV5ePhysics.)
    ((xdna2)                              Xdna2Physics.)
    ((ascend-discrete-cube ascend-910b discrete-cube) Ascend910BPhysics.)
    (else fallback)))

(def (%sym->c-ident sym)
  (let* ((s (symbol->string (if (symbol? sym) sym 'npu_shadow_op)))
         (n (string-length s))
         (out (make-string n #\_)))
    (let lp ((i 0))
      (if (fx>= i n)
        (string->symbol out)
        (let ((ch (string-ref s i)))
          (string-set! out i
            (if (or (char-alphabetic? ch) (char-numeric? ch) (char=? ch #\_))
              ch
              #\_))
          (lp (fx+ i 1)))))))

(def (admit-npu-shadow-candidate
       spec
       local-platform-id:        (local-plat 'ascend-discrete-cube)
       local-sram-ceiling-bytes: (local-sram 262144)
       physics:                  (phys-opt #f)
       ast:                      (ast-opt #f)
       abba-spec:                (abba-opt #f)
       knowledge-ledger:         (ledger-opt '()))
  (let* ((get-sym   (lambda (ks sym defv)
                      (npu-config-sym (npu-config-get spec ks sym defv) defv)))
         (peer-plat (get-sym "target_platform_id" 'target-platform-id local-plat))
         (peer-sram (let ((v (npu-config-get spec "max_sram_ceiling_bytes" 'max-sram-ceiling-bytes local-sram)))
                      (if (fixnum? v) v -1)))
         (sku-sym   (get-sym "sku" 'sku #f))
         (phys0     (or phys-opt
                        (and sku-sym (resolve-npu-physics sku-sym))
                        (%resolve-sku-from-platform local-plat Ascend910BPhysics.)))
         (op-id     (get-sym "op_id" 'op-id 'npu_shadow_op))
         (k-ident   (%sym->c-ident op-id))
         (regime    (get-sym "regime" 'regime 'general))
         (db        (let ((v (npu-config-get spec "double_buffer" 'double-buffer 2)))
                      (if (fixnum? v) v 2)))
         (qdt       (get-sym "quant_dtype" 'quant-dtype 'fp16))
         (topo      (get-sym "topology" 'topology 'tri-core))
         (epi       (get-sym "epilogue_vec" 'epilogue-vec 'silu))
         (mt        (let ((v (npu-config-get spec "m_tile" 'm-tile 32))) (if (fixnum? v) v 32)))
         (nt        (let ((v (npu-config-get spec "n_tile" 'n-tile 64))) (if (fixnum? v) v 64)))
         (kt        (let ((v (npu-config-get spec "k_tile" 'k-tile 64))) (if (fixnum? v) v 64)))
         (ks        (let ((v (npu-config-get spec "k_tiles" 'k-tiles 4))) (if (fixnum? v) v 4)))
         (ws        (let ((v (npu-config-get spec "wave_tiles" 'wave-tiles 2))) (if (fixnum? v) v 2)))
         (abba-in   (or abba-opt (npu-config-get spec "abba_trace" 'abba-trace #f)))
         (reject    (lambda (outc reasons)
                      (.cc ReceiptBase.
                           receipt-kind:      'npu-shadow-firewall
                           admitted?:         #f
                           reason:            outc
                           local-platform-id: local-plat
                           peer-platform-id:  peer-plat
                           sram-ceiling-bytes: local-sram
                           certified-cst?:    #f
                           hygiene-clean?:    #f
                           pipe-safe?:        #f
                           sram-pools-ok?:    #f
                           abba-passed?:      #f
                           wave-us:           0.0
                           overlap-pct:       0.0
                           bottleneck:        'rejected
                           rejection-reasons: reasons))))
    (cond
      ((or (not (%npu-plat-sym? local-plat))
           (not (%npu-plat-sym? peer-plat))
           (not (eq? peer-plat local-plat)))
       (reject 'heterogeneous-silicon-catalog-rejected (list (cons 'platform (list local-plat peer-plat)))))
      ((or (not (fx= peer-sram local-sram))
           (fx< local-sram 8192) (fx> local-sram 524288)
           (not (fx= (fxmodulo local-sram 256) 0)))
       (reject 'sram-ceiling-mismatch-rejected (list (cons 'sram (list local-sram peer-sram)))))
      ((and (pair? ledger-opt) (npu-knowledge-ledger-blocked? ledger-opt op-id regime))
       (reject 'npu-knowledge-ledger-banned (list (cons 'ledger-ban (list op-id regime)))))
      (else
       (let* ((ast0    (or ast-opt
                           (let ((sched (compose-npu-schedule
                                          double-buffer: db
                                          topology:      topo
                                          quant-dtype:   qdt
                                          epilogue-vec:  epi)))
                             (.call sched .emit-kernel-ast AscendPipeTileLowering.
                                    k-ident ks mt nt kt wave-tiles: ws))))
              (cst0    (tile-kernel-ast->c-tree "ascend" ast0))
              (v-ok?   (begin (c-tree-validate! cst0) #t))
              (ulp-ok? (c-tree-audit-0ulp-clean? cst0))
              (p-rep   (c-tree-audit-npu-pipe-deadlock-report cst0 forbid-pipe-all?: #t))
              (p-ok?   (null? p-rep))
              (h-rep   (c-tree-audit-npu-hygiene-report cst0))
              (h-ok?   (null? h-rep))
              (pools   (c-tree-audit-sram-pools cst0
                         pool-budgets: (.@ phys0 sram-pools-bytes)
                         double-buffer: db))
              (ub-pk   (let ((u (assq 'ub (npu-sram-pool-report-pool-usage-bytes pools))))
                         (if u (cdr u) 0)))
              (s-ok?   (and (npu-sram-pool-report-admitted? pools)
                            (fx<= ub-pk local-sram)))
              (g0      (simulate-c-tree-npu-5pipe-gantt cst0
                         double-buffer: db quant-dtype: qdt physics: phys0))
              (g-ok?   (.@ g0 admitted?))
              (ab-rcpt (and abba-in (evaluate-npu-abba-gate abba-in)))
              (ab-ok?  (or (not ab-rcpt) (.@ ab-rcpt admitted?)))
              (bneck0  (if g-ok? (.@ (analyze-cst-npu-bottleneck g0) bound-regime) 'gantt-rejected))
              (reasons (append (if ulp-ok? '() (list (cons 'ulp-violation 'fp16-accum)))
                               p-rep
                               h-rep
                               (if s-ok? '() (list (cons 'sram-overflow (list ub-pk local-sram))))
                               (if g-ok? '() (list (cons 'gantt-rejected (.@ g0 reason))))
                               (if ab-ok? '() (list (cons 'abba-rejected (.@ ab-rcpt reason))))))
              (adm?    (and v-ok? ulp-ok? p-ok? h-ok? s-ok? g-ok? ab-ok?))
              (outc    (cond (adm?         'admitted)
                             ((not h-ok?)  'npu-hygiene-trap-rejected)
                             ((not p-ok?)  'npu-pipe-deadlock-rejected)
                             ((not s-ok?)  'npu-sram-pool-overflow)
                             ((not ulp-ok?) 'npu-zero-ulp-rejected)
                             ((not g-ok?)  'npu-gantt-dag-rejected)
                             (else         (.@ ab-rcpt reason)))))
         (.cc ReceiptBase.
              receipt-kind:       'npu-shadow-firewall
              admitted?:          adm?
              reason:             outc
              local-platform-id:  local-plat
              peer-platform-id:   peer-plat
              sram-ceiling-bytes: local-sram
              certified-cst?:     (and v-ok? ulp-ok? p-ok? s-ok? g-ok?)
              hygiene-clean?:     h-ok?
              pipe-safe?:         p-ok?
              sram-pools-ok?:     s-ok?
              abba-passed?:       ab-ok?
              wave-us:            (if g-ok? (.@ g0 total-us) 0.0)
              overlap-pct:        (if g-ok? (.@ g0 overlap-efficiency-pct) 0.0)
              bottleneck:         bneck0
              rejection-reasons:  reasons))))))

(def (npu-shadow-firewall-receipt->hash rcpt)
  (let ((h (.call rcpt .to-hash)))
    (hash-put! h "local_platform_id"  (symbol->string (.@ rcpt local-platform-id)))
    (hash-put! h "peer_platform_id"   (symbol->string (.@ rcpt peer-platform-id)))
    (hash-put! h "sram_ceiling_bytes" (.@ rcpt sram-ceiling-bytes))
    (hash-put! h "certified_cst"      (.@ rcpt certified-cst?))
    (hash-put! h "hygiene_clean"      (.@ rcpt hygiene-clean?))
    (hash-put! h "pipe_safe"          (.@ rcpt pipe-safe?))
    (hash-put! h "sram_pools_ok"      (.@ rcpt sram-pools-ok?))
    (hash-put! h "abba_passed"        (.@ rcpt abba-passed?))
    (hash-put! h "wave_us"            (.@ rcpt wave-us))
    (hash-put! h "overlap_pct"        (.@ rcpt overlap-pct))
    (hash-put! h "bottleneck"         (symbol->string (.@ rcpt bottleneck)))
    (hash-put! h "rejection_count"    (length (.@ rcpt rejection-reasons)))
    h))
