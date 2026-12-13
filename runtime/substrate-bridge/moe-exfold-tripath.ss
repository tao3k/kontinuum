;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure OOPP-3 Loss-Gated Tri-Path MoE Prefill Router & Protected Spine N
;;; (`runtime/substrate-bridge/moe-exfold-tripath.ss`, ADR-0097 REQ-OOPP-1 / REQ-OOPP-3).
;;;
;;; Strict Plane Separation & Zero-C Guarantee:
;;;   - ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - ZERO `csrc/ffi-*` imports; ZERO hardcoded model names or expert counts.
;;;   - Implements `OoppAndEpistemicAttentionSafety.lean` Theorems 1 & 3:
;;;       * Protected Spine `N` tokens are NEVER halted or folded by `ExFold`.
;;;       * `ExFold` admits cold route `(tok, src)` -> `dst` strictly iff:
;;;           (not protected?) /\ (dst in hot) /\ (loss < tau-fold-bps)
;;;           /\ (fanin(dst) < max-fold-fanin)
;;;       * `tau-fold-bps == 0` degenerates strictly to zero-fold `Audit0ULP` mode.
;;;       * 100% disjoint route conservation across Paths 1, 2, and 3.

(import :clan/poo/object
        :std/sync/atomic)

(export ProtectedSpineMaskProto.
        make-protected-spine-mask
        ExFoldTableProto.
        make-exfold-table
        TriPathMoeRouterProto.
        make-tripath-moe-router
        classify-single-moe-route
        route-moe-prefill-tripath)

(def (%clone-hash-table src)
  (let ((dst (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! dst k v)) src)
    dst))

;; Wait-free COW Protected Spine `N` prototype (`REQ-DELC-64`, 0 mutexes on hot path).
(def ProtectedSpineMaskProto.
  (.o (:: @ [])
      snap-box: (make-atomic-box (make-hash-table-eq))
      .snapshot:
        (lambda ()
          (atomic-box-ref snap-box (memory-order acquire)))
      .protected?:
        (lambda (tok-idx)
          (let ((ht (atomic-box-ref snap-box (memory-order acquire))))
            (and (hash-key? ht tok-idx) #t)))
      .count:
        (lambda ()
          (hash-length (atomic-box-ref snap-box (memory-order acquire))))))

(def (make-protected-spine-mask (token-indices : :list := '()))
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (idx)
                (when (and (integer? idx) (>= idx 0))
                  (hash-put! ht idx #t)))
              token-indices)
    (.mix (.o snap-box: (make-atomic-box ht))
          ProtectedSpineMaskProto.)))

;; Wait-free COW training-free `ExFold` calibration micro-table prototype (`REQ-DELC-64`):
;; maps `(layer . src-expert)` -> list of candidate `(target-expert scale-bps loss-bps)`
;; sorted by ascending `loss-bps` so lowest-loss hot resident target is chosen first.
;; Hot-path `.lookup-candidates` performs ZERO mutex locks via atomic acquire snapshot.
;; RT-83: rejects negative loss/layer/expert, non-positive scale, and self-fold (`src == dst`)
;; fail-closed instead of silently clamping negative corrupt loss to 0!
(def ExFoldTableProto.
  (.o (:: @ [])
      snap-box: (make-atomic-box (make-hash-table))
      .snapshot:
        (lambda ()
          (atomic-box-ref snap-box (memory-order acquire)))
      .register-pair!:
        (lambda (layer src-exp dst-exp scale-bps loss-bps)
          (if (not (and (integer? layer) (>= layer 0)
                        (integer? src-exp) (>= src-exp 0)
                        (integer? dst-exp) (>= dst-exp 0)
                        (not (= src-exp dst-exp))
                        (integer? scale-bps) (> scale-bps 0) (<= scale-bps 20000)
                        (integer? loss-bps) (>= loss-bps 0) (<= loss-bps 10000)))
            #f
            (let ((k    (cons layer src-exp))
                  (item (list dst-exp scale-bps loss-bps)))
              (let cas-lp ()
                (let* ((old  (atomic-box-ref snap-box (memory-order acquire)))
                       (next (%clone-hash-table old))
                       (cur  (or (hash-get next k) '()))
                       (ins  (let lp ((xs cur) (acc '()))
                               (cond
                                ((null? xs) (reverse (cons item acc)))
                                ((<= (caddr item) (caddr (car xs)))
                                 (append (reverse acc) (cons item xs)))
                                (else (lp (cdr xs) (cons (car xs) acc)))))))
                  (hash-put! next k ins)
                  (if (eq? (atomic-box-compare-and-swap! snap-box old next (memory-order acquire-release)) old)
                    #t
                    (cas-lp)))))))
      .lookup-candidates:
        (lambda (layer src-exp)
          (let ((ht (atomic-box-ref snap-box (memory-order acquire))))
            (or (hash-get ht (cons layer src-exp)) '())))
      .size:
        (lambda ()
          (hash-length (atomic-box-ref snap-box (memory-order acquire))))))

(def (make-exfold-table (triples : :list := '()))
  ;; Optional initial list of `(layer src-exp dst-exp scale-bps loss-bps)`.
  (let ((tbl (.mix (.o snap-box: (make-atomic-box (make-hash-table)))
                   ExFoldTableProto.)))
    (for-each
      (lambda (t)
        (when (and (list? t) (>= (length t) 5))
          (.call tbl .register-pair!
                 (list-ref t 0) (list-ref t 1) (list-ref t 2)
                 (list-ref t 3) (list-ref t 4))))
      triples)
    tbl))

(def (%hot-ht-has? hot-ht layer eid)
  (or (hash-key? hot-ht (cons layer eid))
      (hash-key? hot-ht eid)))

(def (%fanin-ht-get fanin-ht layer dst)
  (or (hash-get fanin-ht (cons layer dst))
      (hash-get fanin-ht dst)
      0))

;; Pure single-route classifier (`OoppAndEpistemicAttentionSafety.lean` Thm 3).
;; Returns `(values path dst-exp eff-weight-bps loss-bps)` where `path` is:
;;   - `'gpu-hot`        (Path 1: already hot resident in EMMU/VPT)
;;   - `'exfold-merged`  (Path 2: zero-I/O scalar fold into hot `dst-exp`)
;;   - `'cold-offload`   (Path 3: protected spine `N`, high-loss, or fan-in saturated)
(def (classify-single-moe-route layer tok-idx src-exp weight-bps
                                protected? hot-ht exfold-tbl fanin-ht
                                tau-fold-bps max-fold-fanin)
  (let ((wb (if (and (integer? weight-bps) (> weight-bps 0)) weight-bps 0)))
    (cond
     ((%hot-ht-has? hot-ht layer src-exp)
      (values 'gpu-hot src-exp wb 0))
     ((or protected? (<= tau-fold-bps 0) (<= max-fold-fanin 0) (not exfold-tbl))
      (values 'cold-offload src-exp wb 10000))
     (else
      (let lp ((cands (.call exfold-tbl .lookup-candidates layer src-exp)))
        (if (null? cands)
          (values 'cold-offload src-exp wb 10000)
          (let* ((c      (car cands))
                 (dst    (car c))
                 (sc-bps (cadr c))
                 (ls-bps (caddr c))
                 (fi     (%fanin-ht-get fanin-ht layer dst)))
            (if (and (%hot-ht-has? hot-ht layer dst)
                     (>= ls-bps 0)
                     (> sc-bps 0)
                     (< ls-bps tau-fold-bps)
                     (< fi max-fold-fanin))
              (let ((eff-w (quotient (* wb sc-bps) 10000)))
                (values 'exfold-merged dst eff-w ls-bps))
              (lp (cdr cands))))))))))

;; Route a full batch of MoE prefill assignments into 3 strictly disjoint paths.
;; Each route entry is `(list layer tok-idx src-exp weight-bps)`.
;; RT-83: `hot-expert-ids` accepts `(layer . eid)` pairs for multi-layer batches OR
;; plain fixnums `eid` scoped strictly to the first route's layer (zero cross-layer
;; aliasing!); `fanin-ht` is ALWAYS keyed per `(layer . dst)`.
;; Splits Path 3 (`cold-offload`) by cold-expert multiplicity:
;;   - count >= `pdscope-min-tokens` -> `'pdscope-prefetch` (2-layer lookahead DMA)
;;   - isolated long-tail count < `pdscope-min-tokens` & `cpu-i8mm-avail?` -> `'dops-i8mm-cpu`
(def (route-moe-prefill-tripath routes spine-mask hot-expert-ids exfold-tbl
                                tau-fold-bps: (tau-bps 150)
                                max-fold-fanin: (max-fi 4)
                                pdscope-min-tokens: (pd-min 4)
                                cpu-i8mm-avail?: (i8mm-ok? #t))
  (let ((hot-ht    (make-hash-table))
        (fanin-ht  (make-hash-table))
        (default-l (if (pair? routes) (list-ref (car routes) 0) 0))
        (hot-out   '())
        (fold-out  '())
        (cold-raw  '())
        (cold-cnts (make-hash-table))
        (prot-kept 0)
        (fi-blocks 0))
    (for-each (lambda (entry)
                (cond
                 ((pair? entry)
                  (hash-put! hot-ht (cons (car entry) (cdr entry)) #t))
                 ((integer? entry)
                  (hash-put! hot-ht (cons default-l entry) #t))))
              hot-expert-ids)
    (for-each
      (lambda (r)
        (let* ((layer  (list-ref r 0))
               (tok    (list-ref r 1))
               (src    (list-ref r 2))
               (wbps   (list-ref r 3))
               (prot?  (and spine-mask (.call spine-mask .protected? tok))))
          (let-values (((path dst eff-w loss-bps)
                        (classify-single-moe-route
                          layer tok src wbps prot? hot-ht exfold-tbl fanin-ht
                          tau-bps max-fi)))
            (cond
             ((eq? path 'gpu-hot)
              (set! hot-out (cons (list layer tok dst eff-w 'direct) hot-out)))
             ((eq? path 'exfold-merged)
              (let ((fk (cons layer dst)))
                (hash-put! fanin-ht fk (+ (or (hash-get fanin-ht fk) 0) 1)))
              (set! fold-out (cons (list layer tok src dst eff-w loss-bps) fold-out))
              (set! hot-out  (cons (list layer tok dst eff-w 'folded) hot-out)))
             (else
              (when prot? (set! prot-kept (+ prot-kept 1)))
              ;; Detect whether a non-protected eligible low-loss target hit fan-in cap.
              (when (and (not prot?) (> tau-bps 0) exfold-tbl)
                (let lp ((cs (.call exfold-tbl .lookup-candidates layer src)))
                  (when (pair? cs)
                    (let ((d (car (car cs))) (l (caddr (car cs))))
                      (if (and (%hot-ht-has? hot-ht layer d) (>= l 0) (< l tau-bps)
                               (>= (%fanin-ht-get fanin-ht layer d) max-fi))
                        (set! fi-blocks (+ fi-blocks 1))
                        (lp (cdr cs)))))))
              (let ((ck (cons layer src)))
                (hash-put! cold-cnts ck (+ (or (hash-get cold-cnts ck) 0) 1)))
              (set! cold-raw (cons r cold-raw)))))))
      routes)
    (let ((pdscope-out '())
          (i8mm-out    '())
          (total       (length routes)))
      (for-each
        (lambda (r)
          (let* ((ck  (cons (list-ref r 0) (list-ref r 2)))
                 (cnt (or (hash-get cold-cnts ck) 1)))
            (if (and i8mm-ok? (< cnt pd-min))
              (set! i8mm-out (cons r i8mm-out))
              (set! pdscope-out (cons r pdscope-out)))))
        cold-raw)
      (let* ((n-fold (length fold-out))
             (n-cold (length cold-raw))
             (n-hot-direct (- total n-fold n-cold))
             (fold-ratio-bps (if (> total 0) (quotient (* n-fold 10000) total) 0)))
        (hash ("total_routes"          total)
              ("hot_direct_count"      n-hot-direct)
              ("exfold_count"          n-fold)
              ("cold_total_count"      n-cold)
              ("pdscope_prefetch_count" (length pdscope-out))
              ("dops_i8mm_cpu_count"   (length i8mm-out))
              ("protected_cold_count"  prot-kept)
              ("fanin_blocks_count"    fi-blocks)
              ("exfold_ratio_bps"      fold-ratio-bps)
              ("gpu_hot_batch"         (reverse hot-out))
              ("exfold_merged"         (reverse fold-out))
              ("pdscope_prefetch"      (reverse pdscope-out))
              ("dops_i8mm_cpu"         (reverse i8mm-out))
              ("max_fanin_seen"
               (let lp ((ks (hash-keys fanin-ht)) (mx 0))
                 (if (null? ks) mx (lp (cdr ks) (max mx (or (hash-get fanin-ht (car ks)) 0)))))))))))

(def TriPathMoeRouterProto.
  (.o (:: @ [])
      exfold-table: #f
      tau-fold-bps: 150
      max-fold-fanin: 4
      pdscope-min-tokens: 4
      cpu-i8mm-avail?: #t
      .route-prefill:
        (lambda (routes spine-mask hot-expert-ids)
          (route-moe-prefill-tripath
            routes spine-mask hot-expert-ids exfold-table
            tau-fold-bps: tau-fold-bps
            max-fold-fanin: max-fold-fanin
            pdscope-min-tokens: pdscope-min-tokens
            cpu-i8mm-avail?: cpu-i8mm-avail?))))

(def (make-tripath-moe-router exfold-tbl
                              tau-fold-bps: (tau 150)
                              max-fold-fanin: (mfi 4)
                              pdscope-min-tokens: (pmin 4)
                              cpu-i8mm-avail?: (i8mm? #t))
  (.mix (.o exfold-table: exfold-tbl
            tau-fold-bps: tau
            max-fold-fanin: mfi
            pdscope-min-tokens: pmin
            cpu-i8mm-avail?: i8mm?)
        TriPathMoeRouterProto.))
