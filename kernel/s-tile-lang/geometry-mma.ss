;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Subgroup MMA Warp-Grid & Register-Stream Algebra
;;; (`kernel/s-tile-lang/geometry-mma.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang/objects`; never import directly.

(import (only-in :clan/poo/object .@ .call)
        "./lowering.ss"
        "./syntax.ss"
        (only-in "./geometry-layout.ss" %log2-exact %sym %iota-step))

(export
  ;; 3. Subgroup MMA Warp-Grid Algebra
  (struct-out mma-warp-grid)
  mma-warp-grid-admissible?
  mma-warp-grid-cell
  mma-warp-grid-owner
  emit-mma-grid-decls
  emit-mma-grid-k-mac!
  emit-mma-grid-store-sram!
  emit-mma-grid-dual-store-sram!
  ;; 4. Zero-SRAM Register-Stream Plan
  (struct-out register-stream-plan))

;; ---------------------------------------------------------------------------
;; 3. Subgroup MMA Warp-Grid Algebra (`mma-warp-grid`)
;; ---------------------------------------------------------------------------

(defstruct mma-warp-grid
  ((bm             : :fixnum)
   (bn             : :fixnum)
   (bk             : :fixnum)
   (mma-m          : :fixnum)
   (mma-n          : :fixnum)
   (mma-k          : :fixnum)
   (warps          : :fixnum)
   (streams        : :fixnum)
   (split-warps?   : :boolean)
   (eff-warps      : :fixnum)
   (warps-m        : :fixnum)
   (warps-n        : :fixnum)
   (tiles-m        : :fixnum)
   (tiles-n        : :fixnum)
   (f16-accum?     : :boolean)
   (gate-accs      : :list)
   (up-accs        : :list)
   (live-acc-count : :fixnum))
  constructor: :init!
  id: tao3k/kontinuum/kernel/s-tile-lang#mma-warp-grid
  transparent: #t
  final: #t)

(def (%mma-pow2? (n : :fixnum)) => :boolean
  (and (fx> n 0) (fx= (fxand n (fx- n 1)) 0)))

;; Single Source of Truth admissibility predicate for Lean-4 subgroup MMA warp-grid
;; partition (`mma_warp_grid_{complete_and_unique_owner,disjoint}`).
(def (mma-warp-grid-admissible? (bm : :fixnum) (bn : :fixnum) (bk : :fixnum)
                                (warps : :fixnum) (streams : :fixnum := 1)
                                (mma-m : :fixnum := 8) (mma-n : :fixnum := 8)
                                (mma-k : :fixnum := 8)
                                warps-m-override: (wm-ovr #f)) => :boolean
  (if (and (fx> bm 0) (fx> bn 0) (fx> bk 0) (fx> warps 0)
           (or (fx= streams 1) (fx= streams 2))
           (fx> mma-m 0) (fx> mma-n 0) (fx> mma-k 0)
           (fx= (fxmodulo bk mma-k) 0)
           (or (not wm-ovr) (and (fixnum? wm-ovr) (fx> wm-ovr 0))))
    (let* ((cells-m (fxquotient bm mma-m))
           (cells-n (fxquotient bn mma-n))
           (split?  (and (fx= streams 2) (fx= cells-m 1)
                         (or (fx>= warps 8)
                             (and (fx>= warps 4) (fx< cells-n warps)))))
           (eff-w   (if split? (fxquotient warps 2) warps))
           (warps-m (if wm-ovr
                      wm-ovr
                      (fxmin cells-m
                             (if (and (fx>= cells-m 4) (fx>= cells-n 2) (fx>= eff-w 8))
                               (fxquotient eff-w 2)
                               eff-w))))
           (warps-n (if (fx> warps-m 0) (fxquotient eff-w warps-m) 0))
           (tiles-m (if (fx> warps-m 0) (fxquotient cells-m warps-m) 0))
           (tiles-n (if (fx> warps-n 0) (fxquotient cells-n warps-n) 0)))
      (and (fx> cells-m 0) (fx> cells-n 0)
           (fx> warps-m 0) (fx> warps-n 0)
           (%mma-pow2? warps-n)
           (or (not split?) (and (fx= (fxmodulo warps 2) 0) (%mma-pow2? eff-w)))
           (fx= (fx* warps-m warps-n) eff-w)
           (fx= (fx* warps-m (fx* tiles-m mma-m)) bm)
           (fx= (fx* warps-n (fx* tiles-n mma-n)) bn)))
    #f))

(defmethod {:init! mma-warp-grid}
  (lambda (self (bm : :fixnum) (bn : :fixnum) (bk : :fixnum)
                (warps : :fixnum) (accum-prec : :symbol)
                (streams : :fixnum := 1)
                (mma-m : :fixnum := 8)
                (mma-n : :fixnum := 8)
                (mma-k : :fixnum := 8)
                warps-m-override: (wm-ovr #f)
                acc-prefixes: (acc-pfx #f))
    (unless (mma-warp-grid-admissible? bm bn bk warps streams mma-m mma-n mma-k
                                       warps-m-override: wm-ovr)
      (error "make-mma-warp-grid: invalid subgroup MMA tile partition"
             bm bn bk warps streams wm-ovr))
    (when (and acc-pfx
               (not (and (list? acc-pfx)
                         (fx= (length acc-pfx) 2)
                         (string? (car acc-pfx))
                         (fx> (string-length (car acc-pfx)) 0)
                         (string? (cadr acc-pfx))
                         (fx> (string-length (cadr acc-pfx)) 0))))
      (error "make-mma-warp-grid: acc-prefixes must be a 2-element list of non-empty strings"
             acc-pfx))
    (let* ((cells-m  (fxquotient bm mma-m))
           (cells-n  (fxquotient bn mma-n))
           (split?   (and (fx= streams 2) (fx= cells-m 1)
                          (or (fx>= warps 8)
                              (and (fx>= warps 4) (fx< cells-n warps)))))
           (eff-w    (if split? (fxquotient warps 2) warps))
           (warps-m  (if wm-ovr
                       wm-ovr
                       (fxmin cells-m
                              (if (and (fx>= cells-m 4) (fx>= cells-n 2) (fx>= eff-w 8))
                                (fxquotient eff-w 2)
                                eff-w))))
           (warps-n  (fxquotient eff-w warps-m))
           (tiles-m  (fxquotient cells-m warps-m))
           (tiles-n  (fxquotient cells-n warps-n))
           (f16?     (eq? accum-prec 'fp16-high-throughput))
           (mk-accs  (lambda (pfx)
                       (if (fx= tiles-m 1)
                         (map (lambda (ni) (%sym pfx ni)) (%iota-step tiles-n 1))
                         (apply append
                           (map (lambda (mi)
                                  (map (lambda (ni) (%sym pfx mi "_" ni)) (%iota-step tiles-n 1)))
                                (%iota-step tiles-m 1)))))))
      (let* ((g-pfx  (cond (acc-pfx (car acc-pfx)) ((or (fx= streams 1) split?) "c") (else "g")))
             (u-pfx  (if acc-pfx (cadr acc-pfx) "u"))
             (g-accs (mk-accs g-pfx))
             (u-accs (if (and (fx= streams 2) (not split?)) (mk-accs u-pfx) '()))
             (live   (fx+ (length g-accs) (length u-accs))))
        (struct-instance-init! self
          bm bn bk mma-m mma-n mma-k warps streams split? eff-w
          warps-m warps-n tiles-m tiles-n f16? g-accs u-accs live)))))

;; Exact Lean 4 bijection helpers (`mma_warp_grid_{complete_and_unique_owner,disjoint}`)
(def (mma-warp-grid-cell (g : mma-warp-grid) (sg : :fixnum) (lt-m : :fixnum) (lt-n : :fixnum))
  (let ((ew (mma-warp-grid-eff-warps g))
        (wn (mma-warp-grid-warps-n g))
        (tm (mma-warp-grid-tiles-m g))
        (tn (mma-warp-grid-tiles-n g)))
    (when (or (fx< sg 0) (fx>= sg ew)
              (fx< lt-m 0) (fx>= lt-m tm)
              (fx< lt-n 0) (fx>= lt-n tn))
      (error "mma-warp-grid-cell: coordinate out of range" sg lt-m lt-n ew tm tn))
    (values (fx+ (fx* (fxquotient sg wn) tm) lt-m)
            (fx+ (fx* (fxmodulo sg wn) tn) lt-n))))

(def (mma-warp-grid-owner (g : mma-warp-grid) (gm : :fixnum) (gn : :fixnum))
  (let* ((wm (mma-warp-grid-warps-m g))
         (wn (mma-warp-grid-warps-n g))
         (tm (mma-warp-grid-tiles-m g))
         (tn (mma-warp-grid-tiles-n g))
         (cm (fx* wm tm))
         (cn (fx* wn tn)))
    (when (or (fx< gm 0) (fx>= gm cm)
              (fx< gn 0) (fx>= gn cn))
      (error "mma-warp-grid-owner: cell coordinate out of range" gm gn cm cn))
    (values (fx+ (fx* (fxquotient gm tm) wn) (fxquotient gn tn))
            (fxmodulo gm tm)
            (fxmodulo gn tn))))

;; Emit accumulator declarations + exact subgroup `(sg_m, sg_n)` coordinates
;; (replaces ALL hand-written accumulator & subgroup-coordinate pyramids in Core!).
(def (emit-mma-grid-decls L (g : mma-warp-grid) emit-sm-sn?: (emit-sm-sn? #f) coords?: (coords? #t)
                         accs?: (accs? #t))
  (let* ((f16?    (mma-warp-grid-f16-accum? g))
         (wm      (mma-warp-grid-warps-m g))
         (wn      (mma-warp-grid-warps-n g))
         (tm      (mma-warp-grid-tiles-m g))
         (tn      (mma-warp-grid-tiles-n g))
         (mma-m   (mma-warp-grid-mma-m g))
         (mma-n   (mma-warp-grid-mma-n g))
         (split?  (mma-warp-grid-split-warps? g))
         (wn-sh   (%log2-exact wn))
         (wn-msk  (fx- wn 1))
         (eff-sh  (%log2-exact (mma-warp-grid-eff-warps g)))
         (n-step  (fx* tn mma-n))
         (m-step  (fx* tm mma-m))
         (all-acc (append (mma-warp-grid-gate-accs g) (mma-warp-grid-up-accs g))))
    (append
      (if accs?
        (apply append
          (map (lambda (asym) (tile-ir-stmts L (mma-acc-typed f16? ,asym))) all-acc))
        '())
      (cond
        ((not coords?) '())
        (split?
         (tile-ir-stmts L
           (decl uint is_u_sg (shr sg (u ,eff-sh)))
           (decl uint sg_n (* (bit-and sg (u ,wn-msk)) (u ,n-step)))))
        ((fx= wm 1)
         (tile-ir-stmts L
           (decl uint sg_n (* sg (u ,n-step)))))
        (emit-sm-sn?
         (tile-ir-stmts L
           (decl uint sm (shr sg (u ,wn-sh)))
           (decl uint sn (bit-and sg (u ,wn-msk)))
           (decl uint sg_m (* sm (u ,m-step)))
           (decl uint sg_n (* sn (u ,n-step)))))
        (else
         (tile-ir-stmts L
           (decl uint sg_m (* (shr sg (u ,wn-sh)) (u ,m-step)))
           (decl uint sg_n (* (bit-and sg (u ,wn-msk)) (u ,n-step)))))))))

(def (%mma-row-off base-expr (mi : :fixnum) (mma-m : :fixnum))
  (if (fx= mi 0)
    base-expr
    (if (equal? base-expr '(u 0))
      `(u ,(fx* mi mma-m))
      `(+ ,base-expr (u ,(fx* mi mma-m))))))

(def (%mma-col-off base-expr (ni : :fixnum) (mma-n : :fixnum))
  (if (fx= ni 0) base-expr `(+ ,base-expr (u ,(fx* ni mma-n)))))

;; General 2D `(tiles-m x tiles-n)` single-stream K-MAC loop (zero spill: reuses at most 2 A/B frags!).
(def (%emit-stream-k-mac-loop L (g : mma-warp-grid) sa-sym sb-sym sk accs row-expr (unroll? #t)
                              (sb-kmajor? #f) (sb-stride #f))
  (let* ((bk     (mma-warp-grid-bk g))
         (mma-m  (mma-warp-grid-mma-m g))
         (mma-n  (mma-warp-grid-mma-n g))
         (mma-k  (mma-warp-grid-mma-k g))
         (tm     (mma-warp-grid-tiles-m g))
         (tn     (mma-warp-grid-tiles-n g))
         (sb-str (or sb-stride sk))
         (ld-b   (lambda (bsym ni)
                   (let ((ncol (%mma-col-off 'sg_n ni mma-n)))
                     (if sb-kmajor?
                       (tile-ir-stmts L (mma-load ,bsym ,sb-sym sb-str ,ncol kk #f))
                       (tile-ir-stmts L (mma-load ,bsym ,sb-sym sb-str kk ,ncol #t))))))
         (a-decls
           (if (fx<= tm 2)
             (apply append (map (lambda (mi) (tile-ir-stmts L (mma-frag ,(%sym "a" mi)))) (%iota-step tm 1)))
             (tile-ir-stmts L (mma-frag a0) (mma-frag a1))))
         (b-decls
           (if (fx= tn 1)
             (tile-ir-stmts L (mma-frag b0))
             (tile-ir-stmts L (mma-frag b0) (mma-frag b1))))
         (inner
           (if (fx<= tm 2)
             ;; Load all `tm <= 2` A frags once, stream B frags in pairs (2-chunk register reuse)
             (append
               (apply append
                 (map (lambda (mi)
                        (tile-ir-stmts L (mma-load ,(%sym "a" mi) ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f)))
                      (%iota-step tm 1)))
               (apply append
                 (map (lambda (ni-base)
                        (let* ((pair-n (fxmin 2 (fx- tn ni-base)))
                               (nis    (map (lambda (k) (fx+ ni-base k)) (%iota-step pair-n 1))))
                          (append
                            (apply append
                              (map (lambda (k ni) (ld-b (%sym "b" k) ni))
                                   (%iota-step pair-n 1) nis))
                            (apply append
                              (map (lambda (mi)
                                     (apply append
                                       (map (lambda (k ni)
                                              (let ((acc (list-ref accs (fx+ (fx* mi tn) ni))))
                                                (tile-ir-stmts L
                                                  (mma-mulacc ,acc ,(%sym "a" mi) ,(%sym "b" k)))))
                                            (%iota-step pair-n 1) nis)))
                                   (%iota-step tm 1))))))
                      (%iota-step tn 2))))
             ;; `tm > 2` (e.g. `compact-amx` BM=64 `4x4`): ping-pong `a0/a1`, stream B pairs
             (apply append
               (map (lambda (ni-base)
                      (let* ((pair-n (fxmin 2 (fx- tn ni-base)))
                             (nis    (map (lambda (k) (fx+ ni-base k)) (%iota-step pair-n 1))))
                        (append
                          (apply append
                            (map (lambda (k ni) (ld-b (%sym "b" k) ni))
                                 (%iota-step pair-n 1) nis))
                          (apply append
                            (map (lambda (mi)
                                   (let ((asym (if (fx= (fxmodulo mi 2) 0) 'a0 'a1)))
                                     (append
                                       (tile-ir-stmts L
                                         (mma-load ,asym ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f))
                                       (apply append
                                         (map (lambda (k ni)
                                                (let ((acc (list-ref accs (fx+ (fx* mi tn) ni))))
                                                  (tile-ir-stmts L
                                                    (mma-mulacc ,acc ,asym ,(%sym "b" k)))))
                                              (%iota-step pair-n 1) nis)))))
                                 (%iota-step tm 1))))))
                    (%iota-step tn 2)))))
         (loop-s
           (tile-ir-stmts L
             (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u ,mma-k))
               (splice a-decls)
               (splice b-decls)
               (splice inner)))))
    (if unroll?
      (append (tile-ir-stmts L (pragma-unroll)) loop-s)
      loop-s)))

;; General 2D `(tiles-m x tiles-n)` dual-stream (gate + up) K-MAC loop
(def (%emit-dual-stream-k-mac-loop L (g : mma-warp-grid) sa-sym sbg-sym sbu-sym sk row-expr (unroll? #t)
                                   (sb-kmajor? #f) (sb-stride #f))
  (let* ((bk     (mma-warp-grid-bk g))
         (mma-m  (mma-warp-grid-mma-m g))
         (mma-n  (mma-warp-grid-mma-n g))
         (mma-k  (mma-warp-grid-mma-k g))
         (tm     (mma-warp-grid-tiles-m g))
         (tn     (mma-warp-grid-tiles-n g))
         (sb-str (or sb-stride sk))
         (gaccs  (mma-warp-grid-gate-accs g))
         (uaccs  (mma-warp-grid-up-accs g))
         (a-decls
           (if (fx<= tm 2)
             (apply append (map (lambda (mi) (tile-ir-stmts L (mma-frag ,(%sym "a" mi)))) (%iota-step tm 1)))
             (tile-ir-stmts L (mma-frag a0) (mma-frag a1))))
         (b-decls
           (append
             (apply append (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bg" ni)))) (%iota-step tn 1)))
             (apply append (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bu" ni)))) (%iota-step tn 1)))))
         (inner
           (append
             (apply append
               (map (lambda (ni)
                      (let ((ncol (%mma-col-off 'sg_n ni mma-n)))
                        (if sb-kmajor?
                          (tile-ir-stmts L
                            (mma-load ,(%sym "bg" ni) ,sbg-sym sb-str ,ncol kk #f)
                            (mma-load ,(%sym "bu" ni) ,sbu-sym sb-str ,ncol kk #f))
                          (tile-ir-stmts L
                            (mma-load ,(%sym "bg" ni) ,sbg-sym sb-str kk ,ncol #t)
                            (mma-load ,(%sym "bu" ni) ,sbu-sym sb-str kk ,ncol #t)))))
                    (%iota-step tn 1)))
             (apply append
               (map (lambda (mi)
                      (let ((asym (if (fx<= tm 2) (%sym "a" mi) (if (fx= (fxmodulo mi 2) 0) 'a0 'a1))))
                        (append
                          (tile-ir-stmts L
                            (mma-load ,asym ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f))
                          (apply append
                            (map (lambda (ni)
                                   (let ((gacc (list-ref gaccs (fx+ (fx* mi tn) ni)))
                                         (uacc (list-ref uaccs (fx+ (fx* mi tn) ni))))
                                     (tile-ir-stmts L
                                       (mma-mulacc ,gacc ,asym ,(%sym "bg" ni))
                                       (mma-mulacc ,uacc ,asym ,(%sym "bu" ni)))))
                                 (%iota-step tn 1))))))
                    (%iota-step tm 1)))))
         (loop-s
           (tile-ir-stmts L
             (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u ,mma-k))
               (splice a-decls)
               (splice b-decls)
               (splice inner)))))
    (if unroll?
      (append (tile-ir-stmts L (pragma-unroll)) loop-s)
      loop-s)))

;; Emit K-dimension MMA multiply-accumulate loop for ANY `(BM, BN, BK, warps, streams)`!
(def (emit-mma-grid-k-mac! L (g : mma-warp-grid) sa-sym sb-or-g-sym (sb-u-sym #f) (sk : :fixnum := 68)
                           row-guard: (row-guard 'bm) unroll?: (unroll? #t)
                           sb-kmajor?: (sb-kmajor? #f) sb-stride: (sb-stride #f))
  (let* ((wm     (mma-warp-grid-warps-m g))
         (split? (mma-warp-grid-split-warps? g))
         (row-e  (if (fx= wm 1) '(u 0) 'sg_m))
         (wrap   (lambda (stmts)
                   (if (and row-guard (fx> wm 1))
                     (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stmts))))
                     stmts))))
    (cond
      (split?
       (let ((g-loop (%emit-stream-k-mac-loop L g sa-sym sb-or-g-sym sk (mma-warp-grid-gate-accs g) row-e unroll? sb-kmajor? sb-stride))
             (u-loop (%emit-stream-k-mac-loop L g sa-sym sb-u-sym    sk (mma-warp-grid-gate-accs g) row-e unroll? sb-kmajor? sb-stride)))
         (tile-ir-stmts L
           (if (== is_u_sg (u 0))
             ((splice g-loop))
             ((splice u-loop))))))
      ((fx= (mma-warp-grid-streams g) 2)
       (wrap (%emit-dual-stream-k-mac-loop L g sa-sym sb-or-g-sym sb-u-sym sk row-e unroll? sb-kmajor? sb-stride)))
      (else
       (wrap (%emit-stream-k-mac-loop L g sa-sym sb-or-g-sym sk (mma-warp-grid-gate-accs g) row-e unroll? sb-kmajor? sb-stride))))))

;; Emit single-stream MMA accumulator -> SRAM storeback for ANY `(tiles-m x tiles-n)`!
(def (emit-mma-grid-store-sram! L (g : mma-warp-grid) dst-sram (dst-stride : :fixnum)
                                row-base: (row-base-ovr #f) row-guard: (row-guard 'bm)
                                col-sym: (col-sym 'sg_n))
  (let* ((wm    (mma-warp-grid-warps-m g))
         (tm    (mma-warp-grid-tiles-m g))
         (tn    (mma-warp-grid-tiles-n g))
         (mma-m (mma-warp-grid-mma-m g))
         (mma-n (mma-warp-grid-mma-n g))
         (accs  (mma-warp-grid-gate-accs g))
         (row-b (or row-base-ovr (if (fx= wm 1) '(u 0) 'sg_m)))
         (stores
           (apply append
             (map (lambda (mi)
                    (apply append
                      (map (lambda (ni)
                             (let ((acc  (list-ref accs (fx+ (fx* mi tn) ni)))
                                   (ncol (%mma-col-off col-sym ni mma-n))
                                   (nrow (%mma-row-off row-b mi mma-m)))
                               (tile-ir-stmts L (mma-store ,acc ,dst-sram dst-stride ,ncol ,nrow))))
                           (%iota-step tn 1))))
                  (%iota-step tm 1)))))
    (if (and row-guard (fx> wm 1))
      (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stores))))
      stores)))

;; Emit dual-stream (SwiGLU gate + up) MMA accumulator -> SRAM storeback for ANY `(tiles-m x tiles-n)`!
(def (emit-mma-grid-dual-store-sram! L (g : mma-warp-grid) cg-sram cu-sram (dst-stride : :fixnum)
                                     row-base: (row-base-ovr #f) row-guard: (row-guard 'bm))
  (let* ((wm     (mma-warp-grid-warps-m g))
         (tm     (mma-warp-grid-tiles-m g))
         (tn     (mma-warp-grid-tiles-n g))
         (mma-m  (mma-warp-grid-mma-m g))
         (mma-n  (mma-warp-grid-mma-n g))
         (split? (mma-warp-grid-split-warps? g))
         (row-b  (or row-base-ovr (if (fx= wm 1) '(u 0) 'sg_m))))
    (if split?
      (let* ((accs (mma-warp-grid-gate-accs g))
             (g-stores
               (apply append
                 (map (lambda (ni)
                        (let ((acc  (list-ref accs ni))
                              (ncol (%mma-col-off 'sg_n ni mma-n)))
                          (tile-ir-stmts L (mma-store ,acc ,cg-sram dst-stride ,ncol ,row-b))))
                      (%iota-step tn 1))))
             (u-stores
               (apply append
                 (map (lambda (ni)
                        (let ((acc  (list-ref accs ni))
                              (ncol (%mma-col-off 'sg_n ni mma-n)))
                          (tile-ir-stmts L (mma-store ,acc ,cu-sram dst-stride ,ncol ,row-b))))
                      (%iota-step tn 1)))))
        (tile-ir-stmts L
          (if (== is_u_sg (u 0))
            ((splice g-stores))
            ((splice u-stores)))))
      (let* ((gaccs (mma-warp-grid-gate-accs g))
             (uaccs (mma-warp-grid-up-accs g))
             (stores
               (apply append
                 (map (lambda (mi)
                        (apply append
                          (map (lambda (ni)
                                 (let ((gacc (list-ref gaccs (fx+ (fx* mi tn) ni)))
                                       (uacc (list-ref uaccs (fx+ (fx* mi tn) ni)))
                                       (ncol (%mma-col-off 'sg_n ni mma-n))
                                       (nrow (%mma-row-off row-b mi mma-m)))
                                   (tile-ir-stmts L
                                     (mma-store ,gacc ,cg-sram dst-stride ,ncol ,nrow)
                                     (mma-store ,uacc ,cu-sram dst-stride ,ncol ,nrow))))
                               (%iota-step tn 1))))
                      (%iota-step tm 1)))))
        (if (and row-guard (fx> wm 1))
          (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stores))))
          stores)))))

;; ---------------------------------------------------------------------------
;; 4. Zero-SRAM Register-Stream Plan (`register-stream-plan`)
;; ---------------------------------------------------------------------------

(defstruct register-stream-plan
  ((batch-m            : :fixnum)
   (rows-per-tg        : :fixnum)
   (warps              : :fixnum)
   (tg-threads         : :fixnum)
   (static-sram-bytes  : :fixnum)
   (quant-dtype        : :symbol)
   (hoisted-bias-zero? : :boolean))
  constructor: :init!
  id: tao3k/kontinuum/kernel/s-tile-lang#register-stream-plan
  transparent: #t
  final: #t)

(defmethod {:init! register-stream-plan}
  (lambda (self (batch-m : :fixnum)
                (rows-per-tg : :fixnum)
                (warps : :fixnum)
                (quant-dtype : :symbol := 'q4_0))
    (when (or (fx<= batch-m 0) (fx<= rows-per-tg 0) (fx<= warps 0) (fx> warps 32)
              (fx= (string-length (symbol->string quant-dtype)) 0))
      (error "make-register-stream-plan: invalid geometry" batch-m rows-per-tg warps quant-dtype))
    (struct-instance-init! self
      batch-m rows-per-tg warps (fx* warps 32) 0 quant-dtype #t)))
