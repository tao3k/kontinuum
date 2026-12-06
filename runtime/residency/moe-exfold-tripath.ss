;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure OOPP-3 Loss-Gated Tri-Path MoE Prefill Router & Protected Spine N
;;; (`runtime/residency/moe-exfold-tripath.ss`, ADR-0097 REQ-OOPP-1 / REQ-OOPP-3).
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

(import :clan/poo/object)

(export ProtectedSpineMaskProto.
        make-protected-spine-mask
        ExFoldTableProto.
        make-exfold-table
        TriPathMoeRouterProto.
        make-tripath-moe-router
        classify-single-moe-route
        route-moe-prefill-tripath)

;; Open Protected Spine `N` bitset/set prototype (shared by OOPP-1 & OOPP-3).
(def ProtectedSpineMaskProto.
  (.o (:: @ [])
      protected-ht: (make-hash-table-eq)
      .protected?:
        (lambda (tok-idx)
          (and (hash-key? protected-ht tok-idx) #t))
      .count:
        (lambda ()
          (hash-length protected-ht))))

(def (make-protected-spine-mask (token-indices : :list := '()))
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (idx) (hash-put! ht idx #t)) token-indices)
    (.mix (.o protected-ht: ht) ProtectedSpineMaskProto.)))

;; Open training-free `ExFold` calibration micro-table prototype:
;; maps `(layer . src-expert)` -> list of candidate `(target-expert scale-bps loss-bps)`
;; sorted by ascending `loss-bps` so lowest-loss hot resident target is chosen first.
(def ExFoldTableProto.
  (.o (:: @ [])
      entries-ht: (make-hash-table)
      .register-pair!:
        (lambda (layer src-exp dst-exp scale-bps loss-bps)
          (let* ((k    (cons layer src-exp))
                 (cur  (or (hash-get entries-ht k) '()))
                 (item (list dst-exp (max 0 scale-bps) (max 0 loss-bps)))
                 (ins  (let lp ((xs cur) (acc '()))
                         (cond
                          ((null? xs) (reverse (cons item acc)))
                          ((<= (caddr item) (caddr (car xs)))
                           (append (reverse acc) (cons item xs)))
                          (else (lp (cdr xs) (cons (car xs) acc)))))))
            (hash-put! entries-ht k ins)
            (void)))
      .lookup-candidates:
        (lambda (layer src-exp)
          (or (hash-get entries-ht (cons layer src-exp)) '()))
      .size:
        (lambda ()
          (hash-length entries-ht))))

(def (make-exfold-table (triples : :list := '()))
  ;; Optional initial list of `(layer src-exp dst-exp scale-bps loss-bps)`.
  (let ((tbl (.mix (.o entries-ht: (make-hash-table)) ExFoldTableProto.)))
    (for-each
      (lambda (t)
        (.call tbl .register-pair!
               (list-ref t 0) (list-ref t 1) (list-ref t 2)
               (list-ref t 3) (list-ref t 4)))
      triples)
    tbl))

;; Pure single-route classifier (`OoppAndEpistemicAttentionSafety.lean` Thm 3).
;; Returns `(values path dst-exp eff-weight-bps loss-bps)` where `path` is:
;;   - `'gpu-hot`        (Path 1: already hot resident in EMMU/VPT)
;;   - `'exfold-merged`  (Path 2: zero-I/O scalar fold into hot `dst-exp`)
;;   - `'cold-offload`   (Path 3: protected spine `N`, high-loss, or fan-in saturated)
(def (classify-single-moe-route layer tok-idx src-exp weight-bps
                                protected? hot-ht exfold-tbl fanin-ht
                                tau-fold-bps max-fold-fanin)
  (cond
   ((hash-key? hot-ht src-exp)
    (values 'gpu-hot src-exp weight-bps 0))
   ((or protected? (<= tau-fold-bps 0) (<= max-fold-fanin 0) (not exfold-tbl))
    (values 'cold-offload src-exp weight-bps 10000))
   (else
    (let lp ((cands (.call exfold-tbl .lookup-candidates layer src-exp)))
      (if (null? cands)
        (values 'cold-offload src-exp weight-bps 10000)
        (let* ((c      (car cands))
               (dst    (car c))
               (sc-bps (cadr c))
               (ls-bps (caddr c))
               (fi     (or (hash-get fanin-ht dst) 0)))
          (if (and (hash-key? hot-ht dst)
                   (< ls-bps tau-fold-bps)
                   (< fi max-fold-fanin))
            (let ((eff-w (quotient (* (max 0 weight-bps) sc-bps) 10000)))
              (values 'exfold-merged dst eff-w ls-bps))
            (lp (cdr cands)))))))))

;; Route a full batch of MoE prefill assignments into 3 strictly disjoint paths.
;; Each route entry is `(list layer tok-idx src-exp weight-bps)`.
;; Splits Path 3 (`cold-offload`) by cold-expert multiplicity:
;;   - count >= `pdscope-min-tokens` -> `'pdscope-prefetch` (2-layer lookahead DMA)
;;   - isolated long-tail count < `pdscope-min-tokens` & `cpu-i8mm-avail?` -> `'dops-i8mm-cpu`
(def (route-moe-prefill-tripath routes spine-mask hot-expert-ids exfold-tbl
                                tau-fold-bps: (tau-bps 150)
                                max-fold-fanin: (max-fi 4)
                                pdscope-min-tokens: (pd-min 4)
                                cpu-i8mm-avail?: (i8mm-ok? #t))
  (let ((hot-ht    (make-hash-table-eq))
        (fanin-ht  (make-hash-table-eq))
        (hot-out   '())
        (fold-out  '())
        (cold-raw  '())
        (cold-cnts (make-hash-table))
        (prot-kept 0)
        (fi-blocks 0))
    (for-each (lambda (eid) (hash-put! hot-ht eid #t)) hot-expert-ids)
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
              (hash-put! fanin-ht dst (+ (or (hash-get fanin-ht dst) 0) 1))
              (set! fold-out (cons (list layer tok src dst eff-w loss-bps) fold-out))
              (set! hot-out  (cons (list layer tok dst eff-w 'folded) hot-out)))
             (else
              (when prot? (set! prot-kept (+ prot-kept 1)))
              ;; Detect whether a non-protected eligible low-loss target hit fan-in cap.
              (when (and (not prot?) (> tau-bps 0) exfold-tbl)
                (let lp ((cs (.call exfold-tbl .lookup-candidates layer src)))
                  (when (pair? cs)
                    (let ((d (car (car cs))) (l (caddr (car cs))))
                      (if (and (hash-key? hot-ht d) (< l tau-bps)
                               (>= (or (hash-get fanin-ht d) 0) max-fi))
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
