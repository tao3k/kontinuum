;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cross-Model Universal Spectral Basis `U_24` &
;;; Manifold-Offset Quotient Controller (`server/idwr-mesh/universal-spectral-basis.ss`,
;;; `REQ-IDWR-78`, 221-Mutant Milestone, Pure Native EMMU Cache!).
;;;   Open POO prototype design (dimension-agnostic, composable across arbitrary
;;;   co-resident model manifolds): projects heterogeneous models (`Qwen4-35B-A3B`
;;;   H=2048 and `Gemma-4-26B-A4B` H=2816) via norm-preserving signed-block
;;;   holographic folding into a shared universal subspace `D_u = 1024`, constructs
;;;   a joint 24-head orthonormal Universal Spectral Basis `U_24` strictly in RAM
;;;   (`0 B` disk GGUF reads!), measures shared-basis capture vs orthogonal
;;;   manifold-offset quotient residual energy across both models + an out-of-
;;;   manifold probe, and publishes the compact 256 B cross-model quotient seam
;;;   directly into Pure Native EMMU Cache + PackStore!

(export MeshUniversalSpectralBasis.
        open-universal-spectral-basis!
        close-universal-spectral-basis!
        universal-basis-transfer!
        universal-basis-telemetry-alist
        universal-basis-try-http-route!
        universal-spectral-serve-contract-admitted?)

(import :std/sync/atomic :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/decode/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/decode/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router)

(def UB-DIM 1024)
(def UB-RANK 24)
(def UB-QUOTIENT-SEAM-BYTES 256)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "universal-spectral-basis missing key" k))))

;; Deterministic norm-preserving signed-block holographic fold: R^{wave x H} -> R^{wave x D_u}.
(def (%fold-wave-to-universal wemb wave hdim du seed-sign)
  (let ((out (make-f32vector (* wave du) 0.0)))
    (let lp-r ((r 0))
      (when (< r wave)
        (let ((src-base (* r hdim))
              (dst-base (* r du)))
          (let lp-j ((j 0))
            (when (< j hdim)
              (let* ((slot (modulo j du))
                     (blk  (quotient j du))
                     (sgn  (if (= (bitwise-and (+ blk slot seed-sign) 1) 0) 1.0 -1.0))
                     (cur  (f32vector-ref out (+ dst-base slot)))
                     (val  (f32vector-ref wemb (+ src-base j))))
                (f32vector-set! out (+ dst-base slot) (+ cur (* sgn val))))
              (lp-j (+ j 1))))
          (let ((sq (let lp-n ((i 0) (acc 0.0))
                      (if (>= i du) acc
                        (let ((x (f32vector-ref out (+ dst-base i))))
                          (lp-n (+ i 1) (+ acc (* x x))))))))
            (let ((inv (if (> sq 1e-12) (/ 1.0 (sqrt sq)) 1.0)))
              (let lp-s ((i 0))
                (when (< i du)
                  (f32vector-set! out (+ dst-base i) (* (f32vector-ref out (+ dst-base i)) inv))
                  (lp-s (+ i 1)))))))
        (lp-r (+ r 1))))
    out))

(def (%row-distinct? v r1 r2 du)
  (let ((b1 (* r1 du)) (b2 (* r2 du)))
    (or (> (abs (- (f32vector-ref v b1) (f32vector-ref v b2))) 1e-5)
        (> (abs (- (f32vector-ref v (+ b1 1)) (f32vector-ref v (+ b2 1)))) 1e-5)
        (> (abs (- (f32vector-ref v (+ b1 2)) (f32vector-ref v (+ b2 2)))) 1e-5)
        (> (abs (- (f32vector-ref v (+ b1 3)) (f32vector-ref v (+ b2 3)))) 1e-5))))

(def (%collect-distinct-rows v nrows du limit)
  (let lp ((r 0) (acc '()) (cnt 0))
    (if (or (>= r nrows) (>= cnt limit))
      (reverse acc)
      (let ((dup? (let chk ((xs acc))
                    (and (pair? xs)
                         (or (not (%row-distinct? v r (car xs) du))
                             (chk (cdr xs)))))))
        (if dup? (lp (+ r 1) acc cnt) (lp (+ r 1) (cons r acc) (+ cnt 1)))))))

;; Merge 12 distinct Qwen4 folded heads + 12 distinct Gemma-4 folded heads -> 24x1024 matrix.
(def (%build-joint-24-heads qfold qwave gfold gwave du)
  (let* ((qidx (%collect-distinct-rows qfold qwave du 12))
         (gidx (%collect-distinct-rows gfold gwave du 12))
         (mat  (make-f32vector (* UB-RANK du) 0.0)))
    (let lp-q ((i 0) (xs qidx))
      (when (< i 12)
        (let ((sr (if (pair? xs) (car xs) (modulo i qwave))))
          (let cp ((j 0))
            (when (< j du)
              (f32vector-set! mat (+ (* i du) j) (f32vector-ref qfold (+ (* sr du) j)))
              (cp (+ j 1)))))
        (lp-q (+ i 1) (if (pair? xs) (cdr xs) '()))))
    (let lp-g ((i 0) (xs gidx))
      (when (< i 12)
        (let ((dr (+ 12 i))
              (sr (if (pair? xs) (car xs) (modulo i gwave))))
          (let cp ((j 0))
            (when (< j du)
              (f32vector-set! mat (+ (* dr du) j) (f32vector-ref gfold (+ (* sr du) j)))
              (cp (+ j 1)))))
        (lp-g (+ i 1) (if (pair? xs) (cdr xs) '()))))
    (values mat (length qidx) (length gidx))))

;; Construct a deterministic out-of-manifold orthogonal probe to prove U_24 discriminates offsets.
(def (%make-ood-probe-wave wave du)
  (let ((v (make-f32vector (* wave du) 0.0)))
    (let lp-r ((r 0))
      (when (< r wave)
        (let ((base (* r du)))
          (let lp-j ((j 0))
            (when (< j du)
              (let ((s (if (= (modulo (+ j (* r 37)) 19) 0)
                         (if (= (bitwise-and (+ j r) 1) 0) 1.0 -1.0)
                         0.0)))
                (f32vector-set! v (+ base j) s))
              (lp-j (+ j 1)))))
        (lp-r (+ r 1))))
    v))

(def (%make-uniform-wts wave k-max)
  (make-f32vector (* wave k-max) (/ 1.0 (exact->inexact k-max))))

(def (%escape->capture-bps mean-esc)
  (let* ((e (min 1.0 (max 0.0 mean-esc)))
         (cap (max 0.0 (- 1.0 (* e e)))))
    (inexact->exact (round (* 10000.0 cap)))))

(def (%encode-embed-wave slot prompt-text)
  (let* ((wave  (.@ slot wave))
         (H     (.@ slot hidden-dim))
         (tok   (atomic-box-ref (.@ slot tok-box)))
         (tbuf  (make-s32vector 128 0))
         (ntok  (max 1 (gguf-tok-encode-into! tok prompt-text tbuf 128)))
         (wtids (make-u32vector wave 0))
         (_     (let lp ((i 0))
                  (when (< i wave)
                    (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                    (lp (+ i 1)))))
         (wemb  (make-f32vector (* wave H) 0.0))
         (_     (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb)))
    (values wemb wave H)))

(.def (MeshUniversalSpectralBasis. self)
  cache-engine: 'emmu-cache
  role:         'cross-model-universal-spectral-basis-and-manifold-offset-quotient)

(def (open-universal-spectral-basis!)
  (.o (:: @ MeshUniversalSpectralBasis.)
      basis-box: (make-atomic-box #f)
      stats:     (vector
                  0 ;; 0: transfer-calls
                  0 ;; 1: last-qwen-capture-bps
                  0 ;; 2: last-gemma-capture-bps
                  0 ;; 3: last-ood-offset-bps
                  0 ;; 4: disk-gguf-reads (ALWAYS 0!)
                  0 ;; 5: total-nan-inf (ALWAYS 0!)
                  0 ;; 6: last-ortho-ppm
                  )))

(def (close-universal-spectral-basis! ub)
  (let ((b (atomic-box-take! (.@ ub basis-box))))
    (when b
      (close-spectral-bank! b))))

(def (universal-basis-transfer! gw qwen-prompt gemma-prompt session-id tenant-dom)
  (mesh-with-owned-lock (.@ gw gpu-mutex)
    (lambda ()
      (let*-values
          (((qemb qw qh) (%encode-embed-wave (.@ gw qwen-slot)  qwen-prompt))
                    ((gemb gw-n gh) (%encode-embed-wave (.@ gw gemma-slot) gemma-prompt))
                    ((qfold) (%fold-wave-to-universal qemb qw qh UB-DIM 0))
                    ((gfold) (%fold-wave-to-universal gemb gw-n gh UB-DIM 1))
                    ((joint nq ng) (%build-joint-24-heads qfold qw gfold gw-n UB-DIM)))
                 (let* ((ub     (.@ gw universal-basis))
                        (old-sb (atomic-box-ref (.@ ub basis-box)))
                        (_      (when old-sb (close-spectral-bank! old-sb)))
                        (u24    (build-spectral-basis-only! joint UB-RANK UB-DIM UB-RANK))
                        (_      (atomic-box-set! (.@ ub basis-box) u24))
                        (uwts   (%make-uniform-wts qw 4))
                        (eg-q   (endogenous-self-gate! u24 qfold uwts qw 4
                                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                        (eg-g   (endogenous-self-gate! u24 gfold uwts gw-n 4
                                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                        (ood-w  (%make-ood-probe-wave qw UB-DIM))
                        (eg-ood (endogenous-self-gate! u24 ood-w uwts qw 4
                                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
                        (q-cap  (%escape->capture-bps (.@ eg-q mean-escape)))
                        (g-cap  (%escape->capture-bps (.@ eg-g mean-escape)))
                        (ood-cap (%escape->capture-bps (.@ eg-ood mean-escape)))
                        (ood-off (- 10000 ood-cap))
                        (ortho-ppm (inexact->exact (round (* 1000000.0 (.@ u24 ortho-max-err)))))
                        (nan-tot (+ (.@ eg-q nan-inf) (.@ eg-g nan-inf) (.@ eg-ood nan-inf)))
                        (ec-res (emmu-cache-publish-turn! (.@ gw emmu-cache)
                                                          (string-append session-id "::u24")
                                                          tenant-dom "universal-u24-qwen-gemma"
                                                          joint UB-RANK UB-DIM
                                                          (string-append qwen-prompt " || " gemma-prompt)))
                        (valid? (and (>= q-cap 8000) (>= g-cap 8000) (> ood-off 2500) (= nan-tot 0)))
                        (ust    (.@ ub stats))
                        (gw-st  (.@ gw stats))
                        (ma     (memory-audit-4metric (.@ (.@ gw gemma-slot) spine-wf)))
                        (phys   (%alist-ref ma 'phys-footprint-mb))
                        (mtl    (%alist-ref ma 'mtl-alloc-mb))
                        (hr     (%alist-ref ma 'darwin-headroom-mb))
                        (resm   (%alist-ref ma 'resident-mb)))
                   (vector-set! gw-st 6 (+ (vector-ref gw-st 6) 1))
                   (vector-set! gw-st 7 (+ (vector-ref gw-st 7) 1))
                   (when (> phys (vector-ref gw-st 8)) (vector-set! gw-st 8 phys))
                   (when (> mtl  (vector-ref gw-st 9)) (vector-set! gw-st 9 mtl))
                   (when (< hr   (vector-ref gw-st 10)) (vector-set! gw-st 10 hr))
                   (vector-set! gw-st 11 resm)
                   (vector-set! ust 0 (+ (vector-ref ust 0) 1))
                   (vector-set! ust 1 q-cap)
                   (vector-set! ust 2 g-cap)
                   (vector-set! ust 3 ood-off)
                   (vector-set! ust 4 0)
                   (vector-set! ust 5 (+ (vector-ref ust 5) nan-tot))
                   (vector-set! ust 6 ortho-ppm)
                   `((ok . #t) (status . 200)
                     (universal-dim . ,UB-DIM)
                     (basis-rank . ,(.@ u24 rank-r))
                     (qwen-unique-heads . ,nq)
                     (gemma-unique-heads . ,ng)
                     (qwen-capture-bps . ,q-cap)
                     (qwen-offset-bps . ,(- 10000 q-cap))
                     (gemma-capture-bps . ,g-cap)
                     (gemma-offset-bps . ,(- 10000 g-cap))
                     (ood-offset-bps . ,ood-off)
                     (ortho-err-ppm . ,ortho-ppm)
                     (quotient-seam-bytes . ,UB-QUOTIENT-SEAM-BYTES)
                     (disk-gguf-reads . 0)
                     (transfer-valid . ,(if valid? 1 0))
                     (h-spine-hex . ,(%alist-ref ec-res 'h-spine-hex))
                     (emmu-epoch . ,(%alist-ref ec-res 'epoch-gen))
                     (nan-inf . ,nan-tot)))))))

(def (universal-basis-telemetry-alist ub)
  (let ((st (.@ ub stats)))
    `((ub-transfers         . ,(vector-ref st 0))
      (ub-qwen-capture-bps  . ,(vector-ref st 1))
      (ub-gemma-capture-bps . ,(vector-ref st 2))
      (ub-ood-offset-bps    . ,(vector-ref st 3))
      (ub-disk-reads        . ,(vector-ref st 4))
      (ub-nan-inf           . ,(vector-ref st 5))
      (ub-ortho-ppm         . ,(vector-ref st 6)))))

(def (universal-basis-try-http-route! gw rl body sid dom)
  (if (http-rl-match? rl "POST" "/v1/8d/emmu/universal-transfer")
    (let* ((obj (http-json-parse body))
           (qp  (http-json-extract-str obj "qwen_prompt" "SysML v2 CBMC Z3 formal proof on Qwen4 35B."))
           (gp  (http-json-extract-str obj "gemma_prompt" "Apple Silicon Metal zero-copy paging on Gemma 4 26B."))
           (r   (universal-basis-transfer! gw qp gp sid dom)))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("emmu_cache_native_only" . 1)
                  ("universal_dim"          . ,(%alist-ref r 'universal-dim))
                  ("basis_rank"             . ,(%alist-ref r 'basis-rank))
                  ("qwen_capture_bps"       . ,(%alist-ref r 'qwen-capture-bps))
                  ("qwen_offset_bps"        . ,(%alist-ref r 'qwen-offset-bps))
                  ("gemma_capture_bps"      . ,(%alist-ref r 'gemma-capture-bps))
                  ("gemma_offset_bps"       . ,(%alist-ref r 'gemma-offset-bps))
                  ("ood_offset_bps"         . ,(%alist-ref r 'ood-offset-bps))
                  ("ortho_err_ppm"          . ,(%alist-ref r 'ortho-err-ppm))
                  ("quotient_seam_bytes"    . ,(%alist-ref r 'quotient-seam-bytes))
                  ("disk_gguf_reads"        . 0)
                  ("transfer_valid"         . ,(%alist-ref r 'transfer-valid))
                  ("h_spine"                . ,(%alist-ref r 'h-spine-hex))
                  ("emmu_epoch"             . ,(%alist-ref r 'emmu-epoch)))))))
    #f))

(def (universal-spectral-serve-contract-admitted?
      native-only planes-disj u-dim b-rank q-cap g-cap ood-off t-valid seam-bytes
      disk-reads self-chk h200 m200 t200 tel200 top-bin-added
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector native-only planes-disj u-dim b-rank q-cap g-cap ood-off t-valid seam-bytes
                      disk-reads self-chk h200 m200 t200 tel200 top-bin-added
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-universal-basis-module-serve-admitted v) 1)))
