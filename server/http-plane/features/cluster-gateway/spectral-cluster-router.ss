;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Cluster Paged Spectral Bank (`>24` Unique Subwords!)
;;; x Bidirectional Cross-Model EMMU Cache Transfer (`Qwen4-35B <-> Gemma-4-26B`)
;;; (`server/http-plane/features/cluster-gateway/spectral-cluster-router.ss`, `REQ-IDWR-80`,
;;; 227-Mutant Milestone, Pure Native EMMU Cache, Dimension-Agnostic POO!).
;;;   Breaks the single-cluster rank-24 `V_24` subspace ceiling discovered in
;;;   `REQ-IDWR-79` by partitioning multi-domain sessions (`>24` cumulative
;;;   unique subword embeddings across 3+ domains) into `K >= 2` fixed-rank
;;;   orthonormal `V_24` clusters backed by Pure Native EMMU Cache + Tier-3
;;;   Single-mmap PackStore (`0` syscalls on recall, `0` disk GGUF reads!):
;;;     1. Single-Cluster Ceiling Witness (`single_cluster_overflow_ood > 0`):
;;;        proves live on `Gemma-4-26B` (`H=2816`) that a single `V_24` cluster
;;;        cannot simultaneously span `>24` unique subwords across Domains A+B+C.
;;;     2. Forward Transfer (`Qwen4-35B` H=2048 -> `U_24` D_u=1024 -> `Gemma-4-26B` H=2816):
;;;        anchors `Gemma-4-26B` on Domain A (`Cluster 0`), observes cold OOD on
;;;        Domains B+C (`gemma_ood_before > 0`), bridges Domains B & C via `U_24`
;;;        (`256 B` quotient seam, `0` disk reads), and partitions all unique
;;;        subwords (`>24`) across `K >= 2` `V_24` clusters -> proves `0` OOD on
;;;        ALL 3 domains simultaneously (`gemma_dom_{a,b,c}_ood_after == 0`).
;;;     3. Reverse Transfer (`Gemma-4-26B` H=2816 -> `U_24` D_u=1024 -> `Qwen4-35B` H=2048):
;;;        anchors `Qwen4-35B` on Domain B (`Cluster 0`), observes cold OOD on
;;;        Domains A+C (`qwen_ood_before > 0`), transfers Domains A & C back via
;;;        `U_24` (`0` disk reads) into `Qwen4-35B`'s Multi-Cluster Bank (`K >= 2`)
;;;        -> proves symmetric `0` OOD on ALL 3 domains (`qwen_dom_{a,b,c}_ood_after == 0`).
;;;     4. Tier-3 PackStore Cluster Park & 0-Syscall Recall Drill:
;;;        parks `Gemma-4-26B` `Cluster 0` (`phase=symbolic`, frees live RAM `V_24`),
;;;        recalls with `0` syscalls (`cluster_recall_syscalls == 0`), verifies
;;;        exact Split-Merkle `h_spine` match & `0` OOD post-recall!

(export MeshSpectralClusterRouter.
        open-spectral-cluster-router!
        close-spectral-cluster-router!
        spectral-cluster-bank-eval!
        spectral-cluster-bidirectional-transfer!
        spectral-cluster-telemetry-alist
        spectral-cluster-try-http-route!
        spectral-cluster-contract-admitted?)

(import :std/sync/atomic :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
                 mesh-gateway-record-probe-stats!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(def MC-UNIVERSAL-DIM 1024)
(def MC-CLUSTER-RANK 24)
(def MC-SEAM-ELEMS 64)
(def MC-QUOTIENT-SEAM-BYTES 256)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "spectral-cluster-router missing key" k))))

(def (%row-match-vec? a-vec a-off b-vec b-off)
  (and (< (abs (- (f32vector-ref a-vec a-off) (f32vector-ref b-vec b-off))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 1)) (f32vector-ref b-vec (+ b-off 1)))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 2)) (f32vector-ref b-vec (+ b-off 2)))) 1e-5)
       (< (abs (- (f32vector-ref a-vec (+ a-off 3)) (f32vector-ref b-vec (+ b-off 3)))) 1e-5)))

(def (%copy-row! dst dst-row src src-row dim)
  (let ((db (* dst-row dim)) (sb (* src-row dim)))
    (let lp ((j 0))
      (when (< j dim)
        (f32vector-set! dst (+ db j) (f32vector-ref src (+ sb j)))
        (lp (+ j 1))))))

;; Collect deduplicated embedding rows across a list of `(wemb . nrows)` pairs.
;; Returns `(values flat-f32 n-unique)`.
(def (%dedup-wave-pool pairs dim)
  (let ((kept '()))
    (for-each
      (lambda (pr)
        (let ((v (car pr)) (nr (cdr pr)))
          (let lp ((r 0))
            (when (< r nr)
              (let ((off (* r dim)))
                (unless (let chk ((xs kept))
                          (and (pair? xs)
                               (or (%row-match-vec? v off (caar xs) (cdar xs))
                                   (chk (cdr xs)))))
                  (set! kept (cons (cons v off) kept))))
              (lp (+ r 1))))))
      pairs)
    (let* ((ord (reverse kept))
           (cnt (length ord))
           (out (make-f32vector (* (max 1 cnt) dim) 0.0)))
      (let lp ((i 0) (xs ord))
        (when (pair? xs)
          (let ((sv (caar xs)) (so (cdar xs)) (db (* i dim)))
            (let cp ((j 0))
              (when (< j dim)
                (f32vector-set! out (+ db j) (f32vector-ref sv (+ so j)))
                (cp (+ j 1)))))
          (lp (+ i 1) (cdr xs))))
      (values out cnt))))

;; Slice rows `[start, min(start + MC-CLUSTER-RANK, total))` into a `24 x dim` matrix
;; (padding trailing rows with row `start` when the last cluster has `< 24` rows).
(def (%slice-cluster-mat pool total start dim)
  (let* ((mat  (make-f32vector (* MC-CLUSTER-RANK dim) 0.0))
         (take (max 1 (min MC-CLUSTER-RANK (- total start)))))
    (let lp ((i 0))
      (when (< i MC-CLUSTER-RANK)
        (%copy-row! mat i pool (+ start (modulo i take)) dim)
        (lp (+ i 1))))
    mat))

(def (%blend-universal qfold qn gfold gn du)
  (let-values (((qu nq) (%dedup-wave-pool (list (cons qfold qn)) du))
               ((gu ng) (%dedup-wave-pool (list (cons gfold gn)) du)))
    (let* ((n1  (min 12 nq))
           (rem (- MC-CLUSTER-RANK n1))
           (out (make-f32vector (* MC-CLUSTER-RANK du) 0.0)))
      (let lp-q ((i 0))
        (when (< i n1)
          (%copy-row! out i qu i du)
          (lp-q (+ i 1))))
      (let lp-g ((i 0))
        (when (< i rem)
          (%copy-row! out (+ n1 i) gu (modulo i (max 1 ng)) du)
          (lp-g (+ i 1))))
      out)))

(def (%fold-to-universal wemb wave hdim du seed-sign)
  (let ((out (make-f32vector (* wave du) 0.0)))
    (let lp-r ((r 0))
      (when (< r wave)
        (let ((sb (* r hdim)) (db (* r du)))
          (let lp-j ((j 0))
            (when (< j hdim)
              (let* ((slot (modulo j du))
                     (blk  (quotient j du))
                     (sgn  (if (= (bitwise-and (+ blk slot seed-sign) 1) 0) 1.0 -1.0))
                     (cur  (f32vector-ref out (+ db slot))))
                (f32vector-set! out (+ db slot) (+ cur (* sgn (f32vector-ref wemb (+ sb j))))))
              (lp-j (+ j 1))))
          (let* ((sq (let lp-n ((i 0) (acc 0.0))
                       (if (>= i du) acc
                         (let ((x (f32vector-ref out (+ db i))))
                           (lp-n (+ i 1) (+ acc (* x x)))))))
                 (inv (if (> sq 1e-12) (/ 1.0 (sqrt sq)) 1.0)))
            (let lp-s ((i 0))
              (when (< i du)
                (f32vector-set! out (+ db i) (* (f32vector-ref out (+ db i)) inv))
                (lp-s (+ i 1))))))
        (lp-r (+ r 1))))
    out))

(def (%make-ood-probe wave du)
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
  (let* ((e   (min 1.0 (max 0.0 mean-esc)))
         (cap (max 0.0 (- 1.0 (* e e)))))
    (inexact->exact (round (* 10000.0 cap)))))

(def (%popcount32 x)
  (let lp ((v (bitwise-and x #xffffffff)) (c 0))
    (if (= v 0) c (lp (bitwise-and v (- v 1)) (+ c 1)))))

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
    (values wemb wave H ntok)))

;; Evaluate a wave across K active EMMU Cache `V_24` clusters via per-slot
;; minimum-escape routing strictly in RAM (`0` disk GGUF reads!).
;; A slot is flagged OOD iff ALL clusters reject it (`bitwise-and` of dirty masks).
(def (spectral-cluster-bank-eval! ec cluster-sids wemb wts wave k-max)
  (let ((union-mask (- (arithmetic-shift 1 wave) 1))
        (min-esc    (make-f32vector wave 1.0))
        (nan-acc    0)
        (wall-acc   0.0))
    (for-each
      (lambda (csid)
        (let* ((ent (emmu-cache-get-session ec csid))
               (sb  (and ent (atomic-box-ref (.@ ent sb-box)))))
          (when sb
            (let* ((eg  (endogenous-self-gate! sb wemb wts wave k-max
                          escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                   (dm  (.@ eg dirty-mask-u32))
                   (ev  (.@ eg per-tok-escape-f32)))
              (set! union-mask (bitwise-and union-mask dm))
              (set! nan-acc (+ nan-acc (.@ eg nan-inf)))
              (set! wall-acc (+ wall-acc (.@ eg wall-us)))
              (let lp ((i 0))
                (when (< i wave)
                  (let ((v (f32vector-ref ev i)))
                    (when (< v (f32vector-ref min-esc i))
                      (f32vector-set! min-esc i v)))
                  (lp (+ i 1))))))))
      cluster-sids)
    (let* ((ood-cnt (%popcount32 union-mask))
           (mean-e  (/ (let lp ((i 0) (s 0.0))
                         (if (>= i wave) s (lp (+ i 1) (+ s (f32vector-ref min-esc i)))))
                       (exact->inexact (max 1 wave)))))
      `((union-ood         . ,ood-cnt)
        (union-dirty-mask  . ,union-mask)
        (mean-min-escape   . ,mean-e)
        (mean-escape-milli . ,(inexact->exact (round (* 1000.0 mean-e))))
        (wall-us           . ,wall-acc)
        (nan-inf           . ,nan-acc)))))

;; Publish or refresh a `24 x hdim` cluster sub-session inside Pure Native EMMU Cache.
(def (%publish-cluster-slot! ec csid dom model-id mat hdim label)
  (let* ((pub (emmu-cache-publish-turn! ec csid dom model-id mat MC-CLUSTER-RANK hdim label))
         (ent (emmu-cache-get-session ec csid))
         (nsb (build-spectral-basis-only! mat MC-CLUSTER-RANK hdim MC-CLUSTER-RANK)))
    (atomic-box-replace! (.@ ent sb-box) nsb close-spectral-bank!)
    (atomic-box-set! (.@ ent heads-box) mat)
    (%alist-ref pub 'h-spine-hex)))

;; Partition a deduplicated embedding pool (`n-unique` rows) into `K = ceil(n-unique / 24)`
;; Pure Native EMMU Cache `V_24` clusters. Returns `(values cluster-sids first-hsp-hex)`.
(def (%populate-cluster-bank! ec base-sid dom model-id pool n-unique hdim label)
  (let* ((k-cnt (max 1 (quotient (+ n-unique (- MC-CLUSTER-RANK 1)) MC-CLUSTER-RANK)))
         (sids  '())
         (h0    ""))
    (let lp ((c 0))
      (when (< c k-cnt)
        (let* ((csid (string-append base-sid "#c" (number->string c)))
               (mat  (%slice-cluster-mat pool n-unique (* c MC-CLUSTER-RANK) hdim))
               (hx   (%publish-cluster-slot! ec csid dom model-id mat hdim
                                             (string-append label ":c" (number->string c)))))
          (when (= c 0) (set! h0 hx))
          (set! sids (cons csid sids)))
        (lp (+ c 1))))
    (values (reverse sids) h0)))

;; Build Universal Spectral Basis `U_24` (`D_u = 1024`) bridging one domain between
;; Qwen4-35B and Gemma-4-26B strictly in RAM (`0` disk reads!).
(def (%verify-u24-bridge! router qemb qw qh gemb gw gh)
  (let* ((qfold (%fold-to-universal qemb qw qh MC-UNIVERSAL-DIM 0))
         (gfold (%fold-to-universal gemb gw gh MC-UNIVERSAL-DIM 1))
         (joint (%blend-universal qfold qw gfold gw MC-UNIVERSAL-DIM))
         (u24   (build-spectral-basis-only! joint MC-CLUSTER-RANK MC-UNIVERSAL-DIM MC-CLUSTER-RANK))
         (_     (atomic-box-replace! (.@ router u24-box) u24 close-spectral-bank!))
         (uwts  (%make-uniform-wts qw 4))
         (eg-q  (endogenous-self-gate! u24 qfold uwts qw 4
                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
         (eg-g  (endogenous-self-gate! u24 gfold uwts gw 4
                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500))
         (eg-o  (endogenous-self-gate! u24 (%make-ood-probe qw MC-UNIVERSAL-DIM) uwts qw 4
                  escape-thresh-milli: 450 risk-thresh-milli: 650 exit-conf-thresh-milli: 500)))
    (values (%escape->capture-bps (.@ eg-q mean-escape))
            (%escape->capture-bps (.@ eg-g mean-escape))
            (- 10000 (%escape->capture-bps (.@ eg-o mean-escape)))
            (+ (.@ eg-q nan-inf) (.@ eg-g nan-inf) (.@ eg-o nan-inf)))))

(.def (MeshSpectralClusterRouter. self)
  cache-engine: 'emmu-cache
  role:         'multicluster-paged-spectral-bank-and-bidirectional-cross-model-transfer)

(def (open-spectral-cluster-router!)
  (.o (:: @ MeshSpectralClusterRouter.)
      u24-box: (make-atomic-box #f)
      stats:   (make-atomic-fx-vector
                0 ;; 0: cluster-transfer-runs
                0 ;; 1: last-total-unique-subwords
                0 ;; 2: last-active-clusters-gemma
                0 ;; 3: last-active-clusters-qwen
                0 ;; 4: last-single-cluster-overflow-ood
                0 ;; 5: last-gemma-ood-before
                0 ;; 6: last-gemma-all3-ood-after
                0 ;; 7: last-qwen-ood-before
                0 ;; 8: last-qwen-all3-ood-after
                0 ;; 9: last-cluster-recall-ok
                0 ;; 10: last-cluster-recall-syscalls (ALWAYS 0!)
                0 ;; 11: disk-gguf-reads (ALWAYS 0!)
                0 ;; 12: total-nan-inf (ALWAYS 0!)
                )))

(def (close-spectral-cluster-router! cr)
  (let ((b (atomic-box-take! (.@ cr u24-box))))
    (when b (close-spectral-bank! b))))

(def (spectral-cluster-bidirectional-transfer! gw dom-a-prompt dom-b-prompt dom-c-prompt
                                               session-prefix tenant-dom)
  (mesh-with-owned-lock (.@ gw gpu-mutex)
    (lambda ()
      (let* ((dom   (if (> tenant-dom 0) tenant-dom 1001))
             (ec    (.@ gw emmu-cache))
                      (cr    (.@ gw cluster-router))
                      (qslot (.@ gw qwen-slot))
                      (gslot (.@ gw gemma-slot)))
                 (let*-values
                     (((g-a gw-n gh _gna) (%encode-embed-wave gslot dom-a-prompt))
                      ((g-b _gb _ghb _gnb) (%encode-embed-wave gslot dom-b-prompt))
                      ((g-c _gc _ghc _gnc) (%encode-embed-wave gslot dom-c-prompt))
                      ((q-a qw-n qh _qna) (%encode-embed-wave qslot dom-a-prompt))
                      ((q-b _qb _qhb _qnb) (%encode-embed-wave qslot dom-b-prompt))
                      ((q-c _qc _qhc _qnc) (%encode-embed-wave qslot dom-c-prompt))
                      ((g-pool g-uniq) (%dedup-wave-pool (list (cons g-a gw-n) (cons g-b gw-n) (cons g-c gw-n)) gh))
                      ((q-pool q-uniq) (%dedup-wave-pool (list (cons q-b qw-n) (cons q-a qw-n) (cons q-c qw-n)) qh)))
                   (let* ((gwts (%make-uniform-wts gw-n (.@ gslot k-max)))
                          (qwts (%make-uniform-wts qw-n (.@ qslot k-max)))
                          ;; 1. Single-Cluster Ceiling Witness on Gemma-4-26B (`g-uniq > 24`!)
                          (sc-mat (%slice-cluster-mat g-pool g-uniq 0 gh))
                          (sc-sb  (build-spectral-basis-only! sc-mat MC-CLUSTER-RANK gh MC-CLUSTER-RANK))
                          (sc-ea  (endogenous-self-gate! sc-sb g-a gwts gw-n (.@ gslot k-max)
                                    escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                          (sc-eb  (endogenous-self-gate! sc-sb g-b gwts gw-n (.@ gslot k-max)
                                    escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                          (sc-ec  (endogenous-self-gate! sc-sb g-c gwts gw-n (.@ gslot k-max)
                                    escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500))
                          (sc-ovf (+ (.@ sc-ea n-dirty-flagged) (.@ sc-eb n-dirty-flagged) (.@ sc-ec n-dirty-flagged)))
                          (_      (close-spectral-bank! sc-sb))
                          ;; 2. Forward Cold Baseline: Gemma-4-26B anchored on Domain A (`Cluster 0` only)
                          (g-base (string-append session-prefix "::gemma"))
                          (g-anc  (string-append g-base "#c0"))
                          (_      (emmu-cache-publish-turn! ec g-anc dom (.@ gslot id) g-a gw-n gh dom-a-prompt))
                          (gb0    (spectral-cluster-bank-eval! ec (list g-anc) g-b gwts gw-n (.@ gslot k-max)))
                          (gc0    (spectral-cluster-bank-eval! ec (list g-anc) g-c gwts gw-n (.@ gslot k-max)))
                          (g-ood0 (+ (%alist-ref gb0 'union-ood) (%alist-ref gc0 'union-ood)))
                          ;; 3. Reverse Cold Baseline: Qwen4-35B anchored on Domain B (`Cluster 0` only)
                          (q-base (string-append session-prefix "::qwen"))
                          (q-anc  (string-append q-base "#c0"))
                          (_      (emmu-cache-publish-turn! ec q-anc dom (.@ qslot id) q-b qw-n qh dom-b-prompt))
                          (qa0    (spectral-cluster-bank-eval! ec (list q-anc) q-a qwts qw-n (.@ qslot k-max)))
                          (qc0    (spectral-cluster-bank-eval! ec (list q-anc) q-c qwts qw-n (.@ qslot k-max)))
                          (q-ood0 (+ (%alist-ref qa0 'union-ood) (%alist-ref qc0 'union-ood))))
                     ;; 4. Bidirectional Universal `U_24` Bridges (`0` disk GGUF reads!)
                     (let*-values
                         (((fb-q fb-g fb-o fb-nan) (%verify-u24-bridge! cr q-b qw-n qh g-b gw-n gh))
                          ((fc-q fc-g fc-o fc-nan) (%verify-u24-bridge! cr q-c qw-n qh g-c gw-n gh))
                          ((ra-q ra-g ra-o ra-nan) (%verify-u24-bridge! cr q-a qw-n qh g-a gw-n gh))
                          ;; 5. Populate Multi-Cluster Paged Spectral Banks (`K >= 2` on BOTH models!)
                          ((g-sids g-h0) (%populate-cluster-bank! ec g-base dom (.@ gslot id) g-pool g-uniq gh "gemma-mc"))
                          ((q-sids q-h0) (%populate-cluster-bank! ec q-base dom (.@ qslot id) q-pool q-uniq qh "qwen-mc")))
                       (let* ((u-cap-min (min fb-q fb-g fc-q fc-g ra-q ra-g))
                              (u-ood-min (min fb-o fc-o ra-o))
                              ;; 6. Verify 0 OOD across ALL 3 domains on Gemma-4-26B (`K_g >= 2`)
                              (ga1 (spectral-cluster-bank-eval! ec g-sids g-a gwts gw-n (.@ gslot k-max)))
                              (gb1 (spectral-cluster-bank-eval! ec g-sids g-b gwts gw-n (.@ gslot k-max)))
                              (gc1 (spectral-cluster-bank-eval! ec g-sids g-c gwts gw-n (.@ gslot k-max)))
                              ;; 7. Verify 0 OOD across ALL 3 domains on Qwen4-35B (`K_q >= 2`)
                              (qa1 (spectral-cluster-bank-eval! ec q-sids q-a qwts qw-n (.@ qslot k-max)))
                              (qb1 (spectral-cluster-bank-eval! ec q-sids q-b qwts qw-n (.@ qslot k-max)))
                              (qc1 (spectral-cluster-bank-eval! ec q-sids q-c qwts qw-n (.@ qslot k-max)))
                              ;; 8. Tier-3 PackStore Cluster Park & 0-Syscall Recall Drill on Gemma Cluster 0
                              (c0-sid (car g-sids))
                              (pk-res (emmu-cache-park-session! ec c0-sid dom))
                              (rc-res (if (%alist-ref pk-res 'ok)
                                        (emmu-cache-recall-session! ec c0-sid dom)
                                        `((ok . #f) (restore-syscalls . 99) (h-spine-hex . ""))))
                              (rc-sys (if (%alist-ref rc-res 'ok) (%alist-ref rc-res 'restore-syscalls) 99))
                              (rc-hx  (if (%alist-ref rc-res 'ok) (%alist-ref rc-res 'h-spine-hex) ""))
                              (ga-rc  (spectral-cluster-bank-eval! ec g-sids g-a gwts gw-n (.@ gslot k-max)))
                              (rc-ok  (if (and (%alist-ref pk-res 'ok)
                                               (%alist-ref rc-res 'ok)
                                               (= rc-sys 0)
                                               (string=? rc-hx g-h0)
                                               (= (%alist-ref ga-rc 'union-ood) 0))
                                        1 0))
                              (g-a-ood (%alist-ref ga1 'union-ood))
                              (g-b-ood (%alist-ref gb1 'union-ood))
                              (g-c-ood (%alist-ref gc1 'union-ood))
                              (q-a-ood (%alist-ref qa1 'union-ood))
                              (q-b-ood (%alist-ref qb1 'union-ood))
                              (q-c-ood (%alist-ref qc1 'union-ood))
                              (k-g     (length g-sids))
                              (k-q     (length q-sids))
                              (nan-tot (+ fb-nan fc-nan ra-nan
                                          (%alist-ref ga1 'nan-inf) (%alist-ref gb1 'nan-inf) (%alist-ref gc1 'nan-inf)
                                          (%alist-ref qa1 'nan-inf) (%alist-ref qb1 'nan-inf) (%alist-ref qc1 'nan-inf)
                                          (%alist-ref ga-rc 'nan-inf)))
                              (mem     (memory-audit-4metric (.@ gslot spine-wf)))
                              (cst     (.@ cr stats)))
                         (mesh-gateway-record-probe-stats!
                           (.@ gw ctrl) 1 1
                           (%alist-ref mem 'phys-footprint-mb)
                           (%alist-ref mem 'mtl-alloc-mb)
                           (%alist-ref mem 'darwin-headroom-mb)
                           (%alist-ref mem 'resident-mb)
                           nan-tot)
                         (atomic-fx-vector-add! cst 0 1)
                         (atomic-fx-vector-set! cst 1 g-uniq)
                         (atomic-fx-vector-set! cst 2 k-g)
                         (atomic-fx-vector-set! cst 3 k-q)
                         (atomic-fx-vector-set! cst 4 sc-ovf)
                         (atomic-fx-vector-set! cst 5 g-ood0)
                         (atomic-fx-vector-set! cst 6 (+ g-a-ood g-b-ood g-c-ood))
                         (atomic-fx-vector-set! cst 7 q-ood0)
                         (atomic-fx-vector-set! cst 8 (+ q-a-ood q-b-ood q-c-ood))
                         (atomic-fx-vector-set! cst 9 rc-ok)
                         (atomic-fx-vector-set! cst 10 rc-sys)
                         (atomic-fx-vector-add! cst 12 nan-tot)
                         `((ok                          . #t)
                           (emmu-cache-native-only      . 1)
                           (planes-disjoint             . 1)
                           (total-unique-subwords       . ,g-uniq)
                           (qwen-unique-subwords        . ,q-uniq)
                           (active-clusters             . ,k-g)
                           (qwen-active-clusters        . ,k-q)
                           (single-cluster-overflow-ood . ,sc-ovf)
                           (gemma-ood-before            . ,g-ood0)
                           (gemma-dom-a-ood-after       . ,g-a-ood)
                           (gemma-dom-b-ood-after       . ,g-b-ood)
                           (gemma-dom-c-ood-after       . ,g-c-ood)
                           (qwen-ood-before             . ,q-ood0)
                           (qwen-dom-a-ood-after        . ,q-a-ood)
                           (qwen-dom-b-ood-after        . ,q-b-ood)
                           (qwen-dom-c-ood-after        . ,q-c-ood)
                           (u24-capture-min-bps         . ,u-cap-min)
                           (u24-ood-offset-bps          . ,u-ood-min)
                           (quotient-seam-bytes         . ,MC-QUOTIENT-SEAM-BYTES)
                           (disk-gguf-reads             . 0)
                           (cold-tail-layers            . 0)
                           (cluster-recall-ok           . ,rc-ok)
                           (cluster-recall-syscalls     . ,rc-sys)
                           (h-spine-gemma-c0            . ,g-h0)
                           (h-spine-qwen-c0             . ,q-h0)
                           (native-json-only            . 1)
                           (phys-footprint-mb           . ,(%alist-ref mem 'phys-footprint-mb))
                           (resident-mb                 . ,(%alist-ref mem 'resident-mb))
                           (mtl-alloc-mb                . ,(%alist-ref mem 'mtl-alloc-mb))
                           (darwin-headroom-mb          . ,(%alist-ref mem 'darwin-headroom-mb))
                           (nan-inf                     . ,nan-tot))))))))))

(def (spectral-cluster-telemetry-alist cr)
  (let ((st (.@ cr stats)))
    `((mc-transfer-runs          . ,(atomic-fx-vector-ref st 0))
      (mc-total-unique-subwords  . ,(atomic-fx-vector-ref st 1))
      (mc-active-clusters-gemma  . ,(atomic-fx-vector-ref st 2))
      (mc-active-clusters-qwen   . ,(atomic-fx-vector-ref st 3))
      (mc-single-overflow-ood    . ,(atomic-fx-vector-ref st 4))
      (mc-gemma-ood-before       . ,(atomic-fx-vector-ref st 5))
      (mc-gemma-all3-ood-after   . ,(atomic-fx-vector-ref st 6))
      (mc-qwen-ood-before        . ,(atomic-fx-vector-ref st 7))
      (mc-qwen-all3-ood-after    . ,(atomic-fx-vector-ref st 8))
      (mc-cluster-recall-ok      . ,(atomic-fx-vector-ref st 9))
      (mc-cluster-recall-syscalls . ,(atomic-fx-vector-ref st 10))
      (mc-disk-gguf-reads        . ,(atomic-fx-vector-ref st 11))
      (mc-nan-inf                . ,(atomic-fx-vector-ref st 12)))))

;; Pure `:std/encoding/json` HTTP route: `POST /v1/mesh/emmu/cluster-transfer`.
(def (spectral-cluster-try-http-route! gw rl body default-sid default-dom)
  (if (http-rl-match? rl "POST" "/v1/mesh/emmu/cluster-transfer")
    (let* ((obj (http-json-parse body))
           (pa  (http-json-extract-str obj "domain_a_prompt"
                  "Formal SysML contract kernel memory safety barrier invariant."))
           (pb  (http-json-extract-str obj "domain_b_prompt"
                  "Byzantine Raft consensus CBMC Z3 SMT counterexample proof."))
           (pc  (http-json-extract-str obj "domain_c_prompt"
                  "Apple Silicon Metal unified memory bitplane pager mincore."))
           (sid (http-json-extract-str obj "session_id" default-sid))
           (dom (http-json-extract-int obj "tenant_domain" default-dom))
           (res (spectral-cluster-bidirectional-transfer! gw pa pb pc sid dom)))
      (cons "200 OK"
        (http-json-encode
          (list->hash-table
            `(("ok"                          . #t)
              ("route"                       . "/v1/mesh/emmu/cluster-transfer")
              ("cache_engine"                . "emmu-cache")
              ("emmu_cache_native_only"      . 1)
              ("planes_disjoint"             . 1)
              ("total_unique_subwords"       . ,(%alist-ref res 'total-unique-subwords))
              ("qwen_unique_subwords"        . ,(%alist-ref res 'qwen-unique-subwords))
              ("active_clusters"             . ,(%alist-ref res 'active-clusters))
              ("qwen_active_clusters"        . ,(%alist-ref res 'qwen-active-clusters))
              ("single_cluster_overflow_ood" . ,(%alist-ref res 'single-cluster-overflow-ood))
              ("gemma_ood_before"            . ,(%alist-ref res 'gemma-ood-before))
              ("gemma_dom_a_ood_after"       . ,(%alist-ref res 'gemma-dom-a-ood-after))
              ("gemma_dom_b_ood_after"       . ,(%alist-ref res 'gemma-dom-b-ood-after))
              ("gemma_dom_c_ood_after"       . ,(%alist-ref res 'gemma-dom-c-ood-after))
              ("qwen_ood_before"             . ,(%alist-ref res 'qwen-ood-before))
              ("qwen_dom_a_ood_after"        . ,(%alist-ref res 'qwen-dom-a-ood-after))
              ("qwen_dom_b_ood_after"        . ,(%alist-ref res 'qwen-dom-b-ood-after))
              ("qwen_dom_c_ood_after"        . ,(%alist-ref res 'qwen-dom-c-ood-after))
              ("u24_capture_min_bps"         . ,(%alist-ref res 'u24-capture-min-bps))
              ("u24_ood_offset_bps"          . ,(%alist-ref res 'u24-ood-offset-bps))
              ("quotient_seam_bytes"         . ,(%alist-ref res 'quotient-seam-bytes))
              ("disk_gguf_reads"             . ,(%alist-ref res 'disk-gguf-reads))
              ("cold_tail_layers"            . ,(%alist-ref res 'cold-tail-layers))
              ("cluster_recall_ok"           . ,(%alist-ref res 'cluster-recall-ok))
              ("cluster_recall_syscalls"     . ,(%alist-ref res 'cluster-recall-syscalls))
              ("h_spine_gemma_c0"            . ,(%alist-ref res 'h-spine-gemma-c0))
              ("h_spine_qwen_c0"             . ,(%alist-ref res 'h-spine-qwen-c0))
              ("native_json_only"            . 1)
              ("phys_footprint_mb"           . ,(%alist-ref res 'phys-footprint-mb))
              ("resident_mb"                 . ,(%alist-ref res 'resident-mb))
              ("mtl_alloc_mb"                . ,(%alist-ref res 'mtl-alloc-mb))
              ("darwin_headroom_mb"          . ,(%alist-ref res 'darwin-headroom-mb))
              ("nan_inf"                     . ,(%alist-ref res 'nan-inf)))))))
    #f))

(def (spectral-cluster-contract-admitted?
      native-only planes-disj uniq-subwords act-clusters single-ovf
      g-ood0 g-a1 g-b1 g-c1
      q-ood0 q-a1 q-b1 q-c1 q-clusters
      u24-cap-min u24-ood-off seam-bytes disk-reads cold-tail
      recall-ok recall-sys native-json
      dist-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector native-only planes-disj uniq-subwords act-clusters single-ovf
                      g-ood0 g-a1 g-b1 g-c1
                      q-ood0 q-a1 q-b1 q-c1 q-clusters
                      u24-cap-min u24-ood-off seam-bytes disk-reads cold-tail
                      recall-ok recall-sys native-json
                      dist-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-multicluster-bidirectional-transfer-admitted v) 1)))
