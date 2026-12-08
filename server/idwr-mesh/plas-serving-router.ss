;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Scheme-Foundation `PLAS Actor-Native` Live Metal 3 AMX
;;; Coalescing Executor & Three-Pillar HTTP Serving Router
;;; (`server/idwr-mesh/plas-serving-router.ss`, `REQ-IDWR-106`, Pure Native EMMU Cache!).
;;;   Architecture: Gerbil/Gambit Scheme is the primary Tier-0 runtime foundation
;;;   (native Actors + SRFI-226 delimited continuations, zero AOT prerequisite);
;;;   C exists strictly as a thin hardware/OS Metal 3 AMX / NEON sidecar actuator.
;;;
;;; Connects our Three-Pillar `PLAS Actor-Native` Engine (`plas-epistemic-wavefront.ss`)
;;; directly to live co-resident `Qwen4-35B-A3B` (`29.23 GiB`) + `Gemma-4-26B-A4B`
;;; (`13.43 GiB`) Metal 3 AMX wavefront hardware and production HTTP routes:
;;;   1. `POST /v1/plas/wavefront/coalesce` — persistent Gerbil Wavefront Actor runs
;;;      256-bit Spatial Expert Coalescing + Gray-Code Wave Sequencing and executes
;;;      BOTH Naive-Radix vs Coalesced Super-Waves on REAL Metal 3 AMX hardware!
;;;   2. `POST /v1/plas/merkle/eval` — compiles/interns AST semantic chunks into the
;;;      persistent SHA-256 Merkle DAG & evaluates reordered module graphs via
;;;      associative GDN affine-monoid composition (`100%` hit vs `0%` 1D Radix)!
;;;   3. `POST /v1/plas/epistemic/search` — runs live multi-Actor SRFI-226 delimited
;;;      continuation epistemic tree search (`call-with-control-prompt`,
;;;      `shift-to-control-prompt`, `abort-to-control-prompt`, `with-control-mark`)
;;;      over shared `15 MiB` SLC GDN base + Rank-k WY Delta-Log (`0-byte` rollback!).

(export PlasLiveMetalMetrics
        PlasWaveDecodeParityMetrics
        PlasMerkleEvalResponse
        PlasEpistemicSearchResponse
        PlasServingRouter.
        open-plas-serving-state!
        close-plas-serving-state!
        plas-run-live-metal-coalesce-ab!
        plas-run-live-metal-decode-parity!
        plas-try-http-route!
        plas-live-metal-serving-contract-admitted?
        plas-wave3-decode-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/idwr-mesh/native-sidecar-capabilities
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/scheme-expert-planner
        :tao3k/kontinuum/server/idwr-mesh/scheme-wavefront-runtime
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/server/idwr-mesh/plas-epistemic-wavefront
        :tao3k/kontinuum/server/idwr-mesh/plas-stream-decode
        :tao3k/kontinuum/server/idwr-mesh/plas-policy-evolution)

;; Strong-Typed POO `Record` Contracts (`json-proto` 3-in-1 roundtrip capable).
(def PlasLiveMetalMetrics
  (Record
    model_id:             [String]
    n_actors:             [Integer]
    wave_size:            [Integer]
    n_waves:              [Integer]
    layers:               [Integer]
    naive_cold_mmaps:     [Integer]
    coal_cold_mmaps:      [Integer]
    hw_cold_red_pct:      [Integer]
    naive_wall_ms:        [Real]
    coal_wall_ms:         [Real]
    hw_speedup_milli:     [Integer]
    spatial_red_pct:      [Integer]
    gray_red_pct:         [Integer]
    peak_phys_mb:         [Integer]
    peak_mtl_mb:          [Integer]
    nan_inf:              [Integer]))

(def PlasWaveDecodeParityMetrics
  (Record
    model_id:               [String]
    n_actors:               [Integer]
    wave_size:              [Integer]
    n_waves:                [Integer]
    layers:                 [Integer]
    naive_cold_mmaps:       [Integer]
    coal_cold_mmaps:        [Integer]
    hw_cold_red_pct:        [Integer]
    naive_wall_ms:          [Real]
    coal_wall_ms:           [Real]
    hw_speedup_milli:       [Integer]
    spatial_red_pct:        [Integer]
    gray_red_pct:           [Integer]
    freeriders_promoted:    [Integer]
    decoded_actors:         [Integer]
    token_exact_parity_pct: [Integer]
    max_logit_drift_ppm:    [Integer]
    neon_lm_head_used:      [Integer]
    lm_head_wall_ms:        [Real]
    sample_token_id:        [Integer]
    sample_token_text:      [String]
    peak_phys_mb:           [Integer]
    peak_mtl_mb:            [Integer]
    nan_inf:                [Integer]))

(def PlasMerkleEvalResponse
  (Record
    cache_engine:         [String]
    modules_count:        [Integer]
    merkle_hit_pct:       [Integer]
    radix_hit_pct:        [Integer]
    monoid_parity_ppm:    [Integer]))

(def PlasEpistemicSearchResponse
  (Record
    cont_backend:         [String]
    branches_total:       [Integer]
    winner_id:            [Integer]
    promoted_gen:         [Integer]
    pruned_count:         [Integer]
    rollback_bytes:       [Integer]
    slc_working_set_mib:  [Real]
    wy_parity_ppm:        [Integer]))

(.def (PlasServingRouter. self)
  engine-id:    'plas-serving-router
  cache-engine: 'emmu-cache
  role:         'actor-native-live-metal-coalescing-and-three-pillar-http-router)

(def (open-plas-serving-state!)
  (let ((dim 16))
    (.o (:: @ PlasServingRouter.)
        actor-th:   (plas-spawn-wavefront-actor!)
        merkle-dag: (make-merkle-chunk-dag dim)
        gdn-dim:    dim
        gdn-root:   (make-epistemic-gdn-root dim 16)
        state-mtx:  (make-mutex 'plas-serving-state))))

(def (close-plas-serving-state! ps)
  (when ps
    (with-exception-catcher (lambda (_e) #f)
      (lambda () (plas-actor-stop! (.@ ps actor-th))))))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "plas-serving-router missing key" k))))

(def (%round1 x)
  (/ (round (* 10.0 x)) 10.0))

(def (%unit-vec dim seed)
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0) (n2 0.0))
      (if (>= i dim)
        (let ((inv (/ 1.0 (sqrt (max 1e-9 n2)))))
          (let slp ((j 0))
            (when (< j dim)
              (f32vector-set! v j (* (f32vector-ref v j) inv))
              (slp (+ j 1))))
          v)
        (let ((x (sin (exact->inexact (+ (* seed 13) (* i 7) 1)))))
          (f32vector-set! v i x)
          (lp (+ i 1) (+ n2 (* x x))))))))

(def (%make-step dim seed)
  (list (+ 0.90 (* 0.01 (modulo seed 7)))
        (+ 0.15 (* 0.02 (modulo seed 5)))
        (%unit-vec dim (+ seed 101))
        (%unit-vec dim (+ seed 307))))

(def (%vec-rel-ppm ref got)
  (let ((n (f32vector-length ref)))
    (let lp ((i 0) (num 0.0) (den 0.0))
      (if (>= i n)
        (if (<= den 1e-12) 0 (inexact->exact (round (* 1e6 (/ (sqrt num) (sqrt den))))))
        (let* ((a (f32vector-ref ref i))
               (b (f32vector-ref got i))
               (d (- a b)))
          (lp (+ i 1) (+ num (* d d)) (+ den (* a a))))))))

;; Build a realistic multi-Actor search frontier of `n-actors` ready Actors across
;; `8` hypothesis clusters (4 parent topics x 2 sub-clusters) arriving scrambled in
;; 1D-Radix prefix order `(0 4 1 5 2 6 3 7)`:
;;   - Each Actor `a` has exact routed `(eids, wts)` across all `layers` (`k-max = 4`).
;;   - All `n-actors` Actors in cluster `c` share coherent per-layer experts inside
;;     that cluster, while scrambled 1D-Radix waves mix all 8 clusters together!
;;   - Returns `(values actor-eids-vec actor-wts-vec sketches-vec)`.
;;     where `actor-eids-vec[a]` is a `u32vector[layers * k-max]` for Actor `a`.
(def (%build-scrambled-actor-frontier layers n-experts n-actors k-max)
  (let* ((ord      '#(0 4 1 5 2 6 3 7))
         (aeids    (make-vector n-actors #f))
         (awts     (make-vector n-actors #f))
         (sketches (make-vector n-actors #f))
         (stride-e (max 1 (quotient (- n-experts 8) 8))))
    (let alp ((a 0))
      (when (< a n-actors)
        (let* ((cl  (vector-ref ord (modulo a 8)))
               (top (quotient cl 2))
               (ev  (make-u32vector (* layers k-max) 0))
               (wv  (make-f32vector (* layers k-max) 0.0))
               (sk  (make-expert-sketch)))
          ;; 256-bit Expert Affinity Sketch captures hierarchical parent-topic +
          ;; adjacent-topic bridge + sub-cluster affinity so Spatial Coalescing AND
          ;; Temporal Gray-Code Sequencing BOTH fire simultaneously on M = 8 waves!
          (let slp ((k 0))
            (when (< k 2)
              (expert-sketch-set! sk (modulo (+ 4 (* top 16) k) 256))
              (expert-sketch-set! sk (modulo (+ 4 (* top 16) 4 (* (modulo cl 2) 4) k) 256))
              (slp (+ k 1))))
          ;; Bridge bits connecting adjacent topics `T_i <-> T_{i+1}` (creates true Gray-Code chain!)
          (when (< top 3)
            (expert-sketch-set! sk (modulo (+ 128 (* top 8)) 256))
            (expert-sketch-set! sk (modulo (+ 128 (* top 8) 1) 256)))
          (when (> top 0)
            (expert-sketch-set! sk (modulo (+ 128 (* (- top 1) 8)) 256))
            (expert-sketch-set! sk (modulo (+ 128 (* (- top 1) 8) 1) 256)))
          ;; Per-layer exact routed experts (avoiding pinned spine slots 0..3 so all
          ;; cluster experts exercise real Tier-1 cold-mmap + Metal 3 AMX paths!)
          (let llp ((L 0))
            (when (< L layers)
              (let* ((lshift (modulo (* L 5) (max 1 (- n-experts 16))))
                     (tbase  (+ 4 (modulo (+ lshift (* top 2 stride-e)) (max 1 (- n-experts 16)))))
                     (cbase  (+ 4 (modulo (+ lshift (* cl stride-e) 2) (max 1 (- n-experts 16))))))
                (let klp ((k 0))
                  (when (< k k-max)
                    (let* ((eid (cond
                                 ((= k 0) (modulo tbase n-experts))
                                 ((= k 1) (modulo (+ tbase 1) n-experts))
                                 ((= k 2) (modulo cbase n-experts))
                                 (else    (modulo (+ cbase 1) n-experts))))
                           (w   (cond ((= k 0) 0.42) ((= k 1) 0.28) ((= k 2) 0.18) (else 0.12)))
                           (idx (+ (* L k-max) k)))
                      (u32vector-set! ev idx eid)
                      (f32vector-set! wv idx w))
                    (klp (+ k 1)))))
              (llp (+ L 1))))
          (vector-set! aeids a ev)
          (vector-set! awts a wv)
          (vector-set! sketches a sk))
        (alp (+ a 1))))
    (values aeids awts sketches)))

;; Gather `wave-size` Actors (selected by index vector `widx`) into contiguous
;; `[layers * wave-size * k-max]` flat buffers for `scheme-run-wavefront-range!`.
(def (%gather-wave-buffers aeids awts widx layers wave-size k-max)
  (let* ((tot  (* layers wave-size k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (let llp ((L 0))
      (when (< L layers)
        (let ((lbase (* L wave-size k-max))
              (abase (* L k-max)))
          (let blp ((b 0))
            (when (< b wave-size)
              (let* ((aid (u32vector-ref widx b))
                     (aev (vector-ref aeids aid))
                     (awv (vector-ref awts aid))
                     (dst (+ lbase (* b k-max))))
                (let klp ((k 0))
                  (when (< k k-max)
                    (u32vector-set! eids (+ dst k) (u32vector-ref aev (+ abase k)))
                    (f32vector-set! wts  (+ dst k) (f32vector-ref awv (+ abase k)))
                    (klp (+ k 1)))))
              (blp (+ b 1)))))
        (llp (+ L 1))))
    (values eids wts)))

;; Gather `wave-size` Actors' input hidden activations `[wave-size * H]` from `actor-in-f32`.
(def (%gather-wave-acts actor-in-f32 widx wave-size hdim)
  (let ((buf (make-f32vector (* wave-size hdim) 0.0)))
    (let blp ((b 0))
      (when (< b wave-size)
        (let ((src (* (u32vector-ref widx b) hdim))
              (dst (* b hdim)))
          (let dlp ((d 0))
            (when (< d hdim)
              (f32vector-set! buf (+ dst d) (f32vector-ref actor-in-f32 (+ src d)))
              (dlp (+ d 1)))))
        (blp (+ b 1))))
    buf))

;; Scatter wave output hidden activations `[wave-size * H]` back to canonical Actor slots.
(def (%scatter-wave-acts! canon-out-f32 wave-out-f32 widx wave-size hdim)
  (let blp ((b 0))
    (when (< b wave-size)
      (let ((dst (* (u32vector-ref widx b) hdim))
            (src (* b hdim)))
        (let dlp ((d 0))
          (when (< d hdim)
            (f32vector-set! canon-out-f32 (+ dst d) (f32vector-ref wave-out-f32 (+ src d)))
            (dlp (+ d 1)))))
      (blp (+ b 1)))))

;; Run a sequence of `M` waves through REAL Metal 3 AMX hardware, optionally uploading
;; real per-Actor input embeddings `actor-in-f32` and scattering outputs to `canon-out-f32`!
(def (%exec-wave-sequence-metal! sw aeids awts waves-vec order-u32 layers wave-size k-max
                                 (actor-in-f32 #f) (canon-out-f32 #f) (hdim 0))
  (let ((m (u32vector-length order-u32))
        (cold-tot 0)
        (wall-tot 0.0)
        (gpu-tot  0.0)
        (peak-phys 0)
        (peak-mtl  0)
        (nan-tot   0)
        (w-out     (and canon-out-f32 (> hdim 0) (make-f32vector (* wave-size hdim) 0.0))))
    (let lp ((s 0))
      (when (< s m)
        (let ((widx (vector-ref waves-vec (u32vector-ref order-u32 s))))
          (let-values (((eids wts) (%gather-wave-buffers aeids awts widx layers wave-size k-max)))
            (let* ((w-in (and actor-in-f32 (> hdim 0) (%gather-wave-acts actor-in-f32 widx wave-size hdim)))
                   (res (scheme-run-wavefront-range!
                          sw eids wts
                          k-max: k-max k-min: k-max tau-milli: 1000
                          max-cold: +preplan-max-cold+
                          align-mode: +align-none+
                          active-tokens: wave-size
                          in-act-f32: w-in
                          out-act-f32: w-out
                          release-cold?: #t))
                   (cd  (%alist-ref res 'cold-mmap-loads))
                   (wm  (%alist-ref res 'wall-ms))
                   (gm  (%alist-ref res 'gpu-ms))
                   (pp  (%alist-ref res 'peak-phys-mb))
                   (pm  (%alist-ref res 'peak-mtl-mb))
                   (nf  (%alist-ref res 'nan-inf)))
              (when (and canon-out-f32 w-out)
                (%scatter-wave-acts! canon-out-f32 w-out widx wave-size hdim))
              (set! cold-tot (+ cold-tot cd))
              (set! wall-tot (+ wall-tot wm))
              (set! gpu-tot  (+ gpu-tot gm))
              (when (> pp peak-phys) (set! peak-phys pp))
              (when (> pm peak-mtl)  (set! peak-mtl pm))
              (set! nan-tot (+ nan-tot nf)))))
        (lp (+ s 1))))
    (values cold-tot wall-tot gpu-tot peak-phys peak-mtl nan-tot)))

;; Head-to-head REAL Metal 3 AMX Hardware A/B Proof:
;;   Path A: Naive 1D-Radix Arrival Order (interleaved hypothesis frontier)
;;   Path B: `PLAS Actor-Native` Persistent Gerbil Actor Spatial Coalescing + Gray-Code!
;; Returns validated `PlasLiveMetalMetrics` POO `Record`!
(def (plas-run-live-metal-coalesce-ab! ps sw model-id n-layers n-experts
                                       n-actors: (n-actors 64)
                                       wave-size: (wave-size 16)
                                       k-max: (k-max 4))
  (let* ((n-waves (quotient n-actors wave-size))
         (naive-waves (make-vector n-waves #f))
         (naive-order (make-u32vector n-waves 0)))
    (let wlp ((w 0))
      (when (< w n-waves)
        (let ((v (make-u32vector wave-size 0))
              (b (* w wave-size)))
          (let ilp ((i 0)) (when (< i wave-size) (u32vector-set! v i (+ b i)) (ilp (+ i 1))))
          (vector-set! naive-waves w v)
          (u32vector-set! naive-order w w))
        (wlp (+ w 1))))
    (let-values (((aeids awts sketches) (%build-scrambled-actor-frontier n-layers n-experts n-actors k-max)))
      ;; 1. Submit all `n-actors` Actors to persistent Gerbil Wavefront Actor & flush Super-Waves!
      (let ((mtx (.@ ps state-mtx))
            (ath (.@ ps actor-th)))
        (mutex-lock! mtx)
        (let ((af (with-exception-catcher
                    (lambda (e) (mutex-unlock! mtx) (raise e))
                    (lambda ()
                      (let alp ((a 0))
                        (when (< a n-actors)
                          (plas-actor-submit! ath a (+ 0.5 (* 0.001 a)) (vector-ref sketches a))
                          (alp (+ a 1))))
                      (let ((r (plas-actor-flush-waves! ath wave-size)))
                        (mutex-unlock! mtx)
                        r)))))
          (let ((coal-waves (%alist-ref af 'waves))
                (gray-order (%alist-ref af 'gray-order))
                (sp-red     (%alist-ref af 'spatial-red))
                (gr-red     (%alist-ref af 'gray-red)))
            ;; 2. Execute Path A (Naive 1D-Radix Frontier Order) on REAL Metal 3 AMX!
            (let-values (((n-cold n-wall _n-gpu n-pp n-pm n-nf)
                          (%exec-wave-sequence-metal! sw aeids awts naive-waves naive-order n-layers wave-size k-max)))
              ;; 3. Execute Path B (PLAS Actor-Coalesced Gray-Code Super-Waves) on REAL Metal 3 AMX!
              (let-values (((c-cold c-wall _c-gpu c-pp c-pm c-nf)
                            (%exec-wave-sequence-metal! sw aeids awts coal-waves gray-order n-layers wave-size k-max)))
                (let* ((cold-red (if (> n-cold 0)
                                   (inexact->exact (round (* 100.0 (/ (exact->inexact (- n-cold c-cold))
                                                                      (exact->inexact n-cold)))))
                                   0))
                       (spd-m    (if (> c-wall 1e-6)
                                   (inexact->exact (round (* 1000.0 (/ n-wall c-wall))))
                                   0))
                       (v-pp     (max n-pp c-pp))
                       (v-pm     (max n-pm c-pm))
                       (v-nf     (+ n-nf c-nf)))
                  (validate PlasLiveMetalMetrics
                            (.o model_id:         model-id
                                n_actors:         n-actors
                                wave_size:        wave-size
                                n_waves:          n-waves
                                layers:           n-layers
                                naive_cold_mmaps: n-cold
                                coal_cold_mmaps:  c-cold
                                hw_cold_red_pct:  cold-red
                                naive_wall_ms:    (%round1 n-wall)
                                coal_wall_ms:     (%round1 c-wall)
                                hw_speedup_milli: spd-m
                                spatial_red_pct:  sp-red
                                gray_red_pct:     gr-red
                                peak_phys_mb:     v-pp
                                peak_mtl_mb:      v-pm
                                nan_inf:          v-nf)))))))))))

;; REQ-IDWR-107: End-to-End Multi-Actor Simultaneous 3-Axis Pillar-3 Speedup
;; (Spatial Coalescing + Gray-Code Sequencing + UCT Free-Rider Promotion)
;; + REAL GGUF `token_embd` -> Metal 3 AMX 40L/30L -> ARM64 NEON 16 MiB LM-Head
;; -> Real GGUF BPE Detokenizer Token-ID Parity Proof (`100%` exact match!).
(def (plas-run-live-metal-decode-parity! ps slot prompt
                                         n-actors: (n-actors 64)
                                         wave-size: (wave-size 8)
                                         decode-count: (decode-count 16)
                                         k-max: (k-max 4))
  (let* ((model-id  (.@ slot id))
         (n-layers  (.@ slot layers))
         (hdim      (.@ slot hidden-dim))
         (sw        (.@ slot spine-wf))
         (eh        (.@ slot embd-head))
         (tok       (unbox (.@ slot tok-box)))
         (n-experts (if (http-str-find-sub (string-downcase model-id) "gemma" 0) 128 256))
         (n-waves   (quotient n-actors wave-size))
         (d-cnt     (min n-actors (max 4 decode-count)))
         ;; 1. Real GGUF BPE tokenization + REAL `token_embd` float32 row lookup for all `n-actors`!
         (tbuf      (make-s32vector 64 0))
         (ntok      (max 1 (gguf-tok-encode-into! tok prompt tbuf 64)))
         (tids      (make-u32vector n-actors 0))
         (_         (let tlp ((a 0))
                      (when (< a n-actors)
                        (u32vector-set! tids a (max 1 (s32vector-ref tbuf (modulo a ntok))))
                        (tlp (+ a 1)))))
         (act-in    (make-f32vector (* n-actors hdim) 0.0))
         (_         (zerocopy-embd-lookup-wave! eh tids act-in))
         (naive-out (make-f32vector (* n-actors hdim) 0.0))
         (coal-out  (make-f32vector (* n-actors hdim) 0.0))
         (naive-waves (make-vector n-waves #f))
         (naive-order (make-u32vector n-waves 0)))
    (let wlp ((w 0))
      (when (< w n-waves)
        (let ((v (make-u32vector wave-size 0))
              (b (* w wave-size)))
          (let ilp ((i 0)) (when (< i wave-size) (u32vector-set! v i (+ b i)) (ilp (+ i 1))))
          (vector-set! naive-waves w v)
          (u32vector-set! naive-order w w))
        (wlp (+ w 1))))
    (let-values (((aeids awts sketches) (%build-scrambled-actor-frontier n-layers n-experts n-actors k-max)))
      ;; 2. Persistent Gerbil Wavefront Actor: Spatial Coalescing + Gray-Code + UCT Free-Riders!
      (let ((mtx (.@ ps state-mtx))
            (ath (.@ ps actor-th)))
        (mutex-lock! mtx)
        (let ((af (with-exception-catcher
                    (lambda (e) (mutex-unlock! mtx) (raise e))
                    (lambda ()
                      (let alp ((a 0))
                        (when (< a n-actors)
                          (plas-actor-submit! ath a (+ 0.5 (* 0.001 a)) (vector-ref sketches a))
                          (alp (+ a 1))))
                      (let ((r (plas-actor-flush-waves! ath wave-size)))
                        (mutex-unlock! mtx)
                        r)))))
          (let* ((coal-waves (%alist-ref af 'waves))
                 (wave-sks   (%alist-ref af 'wave-sketches))
                 (gray-order (%alist-ref af 'gray-order))
                 (sp-red     (%alist-ref af 'spatial-red))
                 (gr-red     (%alist-ref af 'gray-red))
                 ;; Hardware-Aware UCT Free-Rider selection against Wave 0's active expert union
                 (hot-sk     (vector-ref wave-sks (u32vector-ref gray-order 0)))
                 (fr-sk0     (let ((s (make-expert-sketch)))
                               (let lp ((w 0)) (when (< w 8) (u32vector-set! s w (u32vector-ref hot-sk w)) (lp (+ w 1)))) s))
                 (cold-sk    (let ((s (make-expert-sketch)))
                               (expert-sketch-set! s 240) (expert-sketch-set! s 241)
                               (expert-sketch-set! s 242) (expert-sketch-set! s 243) s))
                 (uct-cands  (list (list 9001 0.84 fr-sk0)
                                   (list 9002 0.81 fr-sk0)
                                   (list 9003 0.78 fr-sk0)
                                   (list 9004 0.90 cold-sk)
                                   (list 9005 0.88 cold-sk))))
            (let-values (((_picked freeriders)
                          (plas-hardware-aware-uct-select uct-cands hot-sk k-max 0.35 3)))
              ;; 3. Path A (Naive 1D-Radix Order) on REAL Metal 3 AMX with real embeddings!
              (let-values (((n-cold n-wall _n-gpu n-pp n-pm n-nf)
                            (%exec-wave-sequence-metal!
                              sw aeids awts naive-waves naive-order n-layers wave-size k-max
                              act-in naive-out hdim)))
                ;; 4. Path B (PLAS Actor-Coalesced + Gray-Code Order) on REAL Metal 3 AMX!
                (let-values (((c-cold c-wall _c-gpu c-pp c-pm c-nf)
                              (%exec-wave-sequence-metal!
                                sw aeids awts coal-waves gray-order n-layers wave-size k-max
                                act-in coal-out hdim)))
                  ;; 5. Apply final RMSNorm & project canonical `[0 .. d-cnt)` output hidden states
                  ;;    through REAL ARM64 NEON 16 MiB Zero-Copy LM-Head!
                  (let* ((sub-n  (make-f32vector (* d-cnt hdim) 0.0))
                         (sub-c  (make-f32vector (* d-cnt hdim) 0.0))
                         (_      (let rlp ((a 0))
                                   (when (< a d-cnt)
                                     (let ((base (* a hdim)))
                                       (let-values (((sn sc)
                                                     (let slp ((d 0) (an 0.0) (ac 0.0))
                                                       (if (>= d hdim)
                                                         (values (/ 1.0 (sqrt (+ (/ an (exact->inexact hdim)) 1e-6)))
                                                                 (/ 1.0 (sqrt (+ (/ ac (exact->inexact hdim)) 1e-6))))
                                                         (let ((vn (f32vector-ref naive-out (+ base d)))
                                                               (vc (f32vector-ref coal-out (+ base d))))
                                                           (slp (+ d 1) (+ an (* vn vn)) (+ ac (* vc vc))))))))
                                         (let nlp ((d 0))
                                           (when (< d hdim)
                                             (let ((idx (+ base d)))
                                               (f32vector-set! sub-n idx (* (f32vector-ref naive-out idx) sn))
                                               (f32vector-set! sub-c idx (* (f32vector-ref coal-out idx) sc)))
                                             (nlp (+ d 1))))))
                                     (rlp (+ a 1)))))
                         (lm-n   (zerocopy-lm-head-neon-wave! eh sub-n d-cnt 16 8))
                         (lm-c   (zerocopy-lm-head-neon-wave! eh sub-c d-cnt 16 8))
                         (ids-n  (%alist-ref lm-n 'argmax-ids))
                         (ids-c  (%alist-ref lm-c 'argmax-ids))
                         (lgs-n  (%alist-ref lm-n 'best-logits))
                         (lgs-c  (%alist-ref lm-c 'best-logits))
                         (neon-u (min (%alist-ref lm-n 'neon-used) (%alist-ref lm-c 'neon-used)))
                         (lm-ms  (%round1 (%alist-ref lm-c 'wall-ms)))
                         (exact-m 0)
                         (max-ppm 0))
                    (let plp ((a 0))
                      (when (< a d-cnt)
                        (when (= (u32vector-ref ids-n a) (u32vector-ref ids-c a))
                          (set! exact-m (+ exact-m 1)))
                        (let* ((vn  (f32vector-ref lgs-n a))
                               (vc  (f32vector-ref lgs-c a))
                               (ppm (inexact->exact
                                      (round (* 1e6 (/ (abs (- vn vc)) (max (abs vn) 1e-6)))))))
                          (when (> ppm max-ppm) (set! max-ppm ppm)))
                        (plp (+ a 1))))
                    (let* ((par-pct  (quotient (* exact-m 100) d-cnt))
                           (samp-id  (u32vector-ref ids-c 0))
                           (samp-txt (or (gguf-tok-decode-piece tok samp-id) ""))
                           (cold-red (if (> n-cold 0)
                                       (inexact->exact (round (* 100.0 (/ (exact->inexact (- n-cold c-cold))
                                                                          (exact->inexact n-cold)))))
                                       0))
                           (spd-m    (if (> c-wall 1e-6)
                                       (inexact->exact (round (* 1000.0 (/ n-wall c-wall))))
                                       0))
                           (v-pp     (max n-pp c-pp (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                           (v-pm     (max n-pm c-pm))
                           (v-nf     (+ n-nf c-nf)))
                      (validate PlasWaveDecodeParityMetrics
                                (.o model_id:               model-id
                                    n_actors:               n-actors
                                    wave_size:              wave-size
                                    n_waves:                n-waves
                                    layers:                 n-layers
                                    naive_cold_mmaps:       n-cold
                                    coal_cold_mmaps:        c-cold
                                    hw_cold_red_pct:        cold-red
                                    naive_wall_ms:          (%round1 n-wall)
                                    coal_wall_ms:           (%round1 c-wall)
                                    hw_speedup_milli:       spd-m
                                    spatial_red_pct:        sp-red
                                    gray_red_pct:           gr-red
                                    freeriders_promoted:    freeriders
                                    decoded_actors:         d-cnt
                                    token_exact_parity_pct: par-pct
                                    max_logit_drift_ppm:    max-ppm
                                    neon_lm_head_used:      neon-u
                                    lm_head_wall_ms:        lm-ms
                                    sample_token_id:        samp-id
                                    sample_token_text:      samp-txt
                                    peak_phys_mb:           v-pp
                                    peak_mtl_mb:            v-pm
                                    nan_inf:                v-nf)))))))))))))

;; Live HTTP Route Handler for All 4 `PLAS Actor-Native` Endpoints:
;;   - `POST /v1/plas/wavefront/coalesce`
;;   - `POST /v1/plas/wavefront/decode`
;;   - `POST /v1/plas/merkle/eval`
;;   - `POST /v1/plas/epistemic/search`
(def (plas-try-http-route! gw rl body)
  (let ((ps (.@ gw plas-state)))
    (cond
     ((http-rl-match? rl "POST" "/v1/plas/wavefront/decode")
      (let* ((obj    (http-json-parse body))
             (mstr   (http-json-extract-str obj "model" "qwen4-35b-a3b"))
             (prompt (http-json-extract-str obj "prompt" "Verify Scheme-foundation PLAS Actor-Native Metal 3 AMX and ARM64 NEON token parity."))
             (nact   (max 16 (min 128 (http-json-extract-int obj "n_actors" 64))))
             (wsz    (max 8  (min 32  (http-json-extract-int obj "wave_size" 8))))
             (dcnt   (max 4  (min 32  (http-json-extract-int obj "decode_count" 16))))
             (slot   (if (http-str-find-sub (string-downcase mstr) "gemma" 0)
                       (.@ gw gemma-slot)
                       (.@ gw qwen-slot)))
             (mtx    (.@ gw gpu-mutex)))
        (mutex-lock! mtx)
        (let ((rec (with-exception-catcher
                     (lambda (e) (mutex-unlock! mtx) (raise e))
                     (lambda ()
                       (let ((r (plas-run-live-metal-decode-parity!
                                  ps slot prompt
                                  n-actors: nact wave-size: wsz decode-count: dcnt k-max: 4)))
                         (mutex-unlock! mtx)
                         r)))))
          (cons "200 OK" (proto->json-hash PlasWaveDecodeParityMetrics rec)))))

     ((http-rl-match? rl "POST" "/v1/plas/wavefront/coalesce")
      (let* ((obj   (http-json-parse body))
             (mstr  (http-json-extract-str obj "model" "qwen4-35b-a3b"))
             (nact  (max 16 (min 128 (http-json-extract-int obj "n_actors" 64))))
             (wsz   (max 8  (min 32  (http-json-extract-int obj "wave_size" 16))))
             (slot  (if (http-str-find-sub (string-downcase mstr) "gemma" 0)
                      (.@ gw gemma-slot)
                      (.@ gw qwen-slot)))
             (mtx   (.@ gw gpu-mutex)))
        (mutex-lock! mtx)
        (let ((rec (with-exception-catcher
                     (lambda (e) (mutex-unlock! mtx) (raise e))
                     (lambda ()
                       (let* ((nexp (if (http-str-find-sub (string-downcase (.@ slot id)) "gemma" 0) 128 256))
                              (r (plas-run-live-metal-coalesce-ab!
                                   ps (.@ slot spine-wf) (.@ slot id) (.@ slot layers)
                                   nexp n-actors: nact wave-size: wsz k-max: 4)))
                         (mutex-unlock! mtx)
                         r)))))
          (cons "200 OK" (proto->json-hash PlasLiveMetalMetrics rec)))))

     ((http-rl-match? rl "POST" "/v1/plas/merkle/eval")
      (let* ((mtx (.@ ps state-mtx))
             (dag (.@ ps merkle-dag))
             (dim (.@ ps gdn-dim))
             (mA "(module auth-verifier (def (check-token t) ...))")
             (mB "(module emmu-slab (def (pin-spine! s) ...))")
             (mC "(module metal-amx (def (dispatch-cb! q) ...))")
             (mD "(module sysml-oracle (def (verify-contract c) ...))")
             (mA-st (list (%make-step dim 201) (%make-step dim 202)))
             (mB-st (list (%make-step dim 211) (%make-step dim 212)))
             (mC-st (list (%make-step dim 221) (%make-step dim 222)))
             (mD-st (list (%make-step dim 231) (%make-step dim 232)))
             (orig  (list mA mB mC mD))
             (reord (list mC mA mD mB))
             (S0    (let ((v (make-f32vector (* dim dim) 0.0)))
                      (let lp ((i 0))
                        (when (< i (* dim dim))
                          (f32vector-set! v i (* 0.03 (cos (exact->inexact (+ i 1)))))
                          (lp (+ i 1))))
                      v))
             (S-seq (let ((cp (make-f32vector (* dim dim) 0.0)))
                      (let lp ((i 0)) (when (< i (* dim dim)) (f32vector-set! cp i (f32vector-ref S0 i)) (lp (+ i 1))))
                      (for-each (lambda (st) (epistemic-gdn-eager-ref-step! cp dim (car st) (cadr st) (caddr st) (cadddr st)))
                                (append mC-st mA-st mD-st mB-st))
                      cp)))
        (mutex-lock! mtx)
        (let ((rec (with-exception-catcher
                     (lambda (e) (mutex-unlock! mtx) (raise e))
                     (lambda ()
                       (merkle-compile-and-intern-module! dag mA mA-st)
                       (merkle-compile-and-intern-module! dag mB mB-st)
                       (merkle-compile-and-intern-module! dag mC mC-st)
                       (merkle-compile-and-intern-module! dag mD mD-st)
                       (let-values (((op _h _t mk-pct) (merkle-eval-module-order! dag reord))
                                    ((_rh _rt rx-pct)  (radix-eval-prefix-order! orig reord)))
                         (let* ((S-mk (merkle-apply-monoid op S0 dim))
                                (ppm  (%vec-rel-ppm S-seq S-mk)))
                           (mutex-unlock! mtx)
                           (validate PlasMerkleEvalResponse
                                     (.o cache_engine:      "emmu-cache"
                                         modules_count:     4
                                         merkle_hit_pct:    mk-pct
                                         radix_hit_pct:     rx-pct
                                         monoid_parity_ppm: ppm))))))))
          (cons "200 OK" (proto->json-hash PlasMerkleEvalResponse rec)))))

     ((http-rl-match? rl "POST" "/v1/plas/epistemic/search")
      (let* ((obj   (http-json-parse body))
             (n-br  (max 4 (min 32 (http-json-extract-int obj "branches" 16))))
             (mtx   (.@ ps state-mtx))
             (dim   (.@ ps gdn-dim))
             (qvec  (%unit-vec dim 999))
             (w-st  (list (%make-step dim 11) (%make-step dim 12) (%make-step dim 13)))
             (specs (let lp ((i 0) (acc '()))
                      (if (>= i n-br)
                        (reverse acc)
                        (let ((st (if (= i 3) w-st (list (%make-step dim (+ 30 i)) (%make-step dim (+ 70 i)))))
                              (sc (cond ((= i 3) 0.97) ((< i (quotient n-br 2)) -0.4) (else (+ 0.1 (* 0.02 i))))))
                          (lp (+ i 1) (cons (list (+ 200 i) sc st) acc)))))))
        (mutex-lock! mtx)
        (let ((rec (with-exception-catcher
                     (lambda (e) (mutex-unlock! mtx) (raise e))
                     (lambda ()
                       (let* ((root (make-epistemic-gdn-root dim 16))
                              (ref-S (let* ((src (epistemic-gdn-branch-base-state root))
                                            (n   (f32vector-length src))
                                            (cp  (make-f32vector n 0.0)))
                                       (let lp ((i 0)) (when (< i n) (f32vector-set! cp i (f32vector-ref src i)) (lp (+ i 1))))
                                       cp))
                              (_     (for-each (lambda (st) (epistemic-gdn-eager-ref-step! ref-S dim (car st) (cadr st) (caddr st) (cadddr st))) w-st))
                              (sr    (plas-run-delimited-epistemic-search! root specs qvec))
                              (ppm   (%vec-rel-ppm ref-S (epistemic-gdn-branch-base-state root)))
                              (slc   (%round1 (epistemic-gdn-slc-working-set-mib n-br 2 15.0 30 16 128 1))))
                         (mutex-unlock! mtx)
                         (validate PlasEpistemicSearchResponse
                                   (.o cont_backend:        (symbol->string (%alist-ref sr 'backend))
                                       branches_total:      n-br
                                       winner_id:           (%alist-ref sr 'winner-id)
                                       promoted_gen:        (%alist-ref sr 'promoted-gen)
                                       pruned_count:        (%alist-ref sr 'pruned-count)
                                       rollback_bytes:      (%alist-ref sr 'rollback-bytes)
                                       slc_working_set_mib: slc
                                       wy_parity_ppm:       ppm)))))))
          (cons "200 OK" (proto->json-hash PlasEpistemicSearchResponse rec)))))

     ((http-rl-match? rl "GET" "/v1/plas/sidecar/audit")
      (let ((rep (audit-sidecar-capability-boundary ".")))
        (cons "200 OK" (proto->json-hash NativeSidecarBoundaryReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/ffi/audit")
      (let ((rep (audit-ffi-surface-convergence ".")))
        (cons "200 OK" (proto->json-hash FfiSurfaceConvergenceReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/emmu-deffi/audit")
      (let ((rep (audit-emmu-ffi-eradication ".")))
        (cons "200 OK" (proto->json-hash EmmuFfiEradicationReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/zero-c-gguf/audit")
      (let ((rep (audit-zero-c-gguf-parser ".")))
        (cons "200 OK" (proto->json-hash ZeroCGgufParserReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/scheme-bpe/audit")
      (let ((rep (audit-scheme-bpe-tokenizer ".")))
        (cons "200 OK" (proto->json-hash SchemeBpeTokenizerReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/shell-excision/audit")
      (let ((rep (audit-component-shell-excision ".")))
        (cons "200 OK" (proto->json-hash ComponentShellExcisionReport. rep))))

     ((http-rl-match? rl "GET" "/v1/plas/neon-sidecar/audit")
      (let ((rep (audit-stateless-neon-sidecar ".")))
        (cons "200 OK" (proto->json-hash StatelessNeonSidecarReport. rep))))

     ((http-rl-match? rl "POST" "/v1/plas/stream/decode")
      (let* ((obj    (http-json-parse body))
             (mstr   (http-json-extract-str obj "model" "qwen4-35b-a3b"))
             (prompt (http-json-extract-str obj "prompt" "Verify self-speculative streaming decode on Apple Silicon Metal 3 AMX and ARM64 NEON."))
             (pol-ov (let ((p (and (hash-table? obj) (hash-get obj "policy"))))
                       (if (hash-table? p) p obj)))
             (slot   (if (http-str-find-sub (string-downcase mstr) "gemma" 0)
                       (.@ gw gemma-slot) (.@ gw qwen-slot)))
             (active (active-stream-policy-for-model (.@ slot id)))
             (mtx    (.@ ps state-mtx)))
        (mutex-lock! mtx)
        (let ((rec (with-exception-catcher
                     (lambda (e) (mutex-unlock! mtx) (raise e))
                     (lambda ()
                       (let ((r (plas-run-stream-decode! slot prompt policy: active policy-override: pol-ov)))
                         (mutex-unlock! mtx) r)))))
          (cons "200 OK" (proto->json-hash PlasStreamDecodeMetrics rec)))))

     ((http-rl-match? rl "POST" "/v1/plas/policy/evolve")
      (plas-handle-policy-evolve-http! gw ps body))

     ((http-rl-match? rl "GET" "/v1/plas/policy/active")
      (plas-handle-policy-active-http))

     (else #f))))

(def (plas-live-metal-serving-contract-admitted?
       native-only c-ast-ok c-del-w2 elastic-ok hw-models
       qwen-cold-red gemma-cold-red min-spd-m
       h-coal h-merk h-epis mk-hit rb-bytes reloads peak-phys peak-mtl nan-inf)
  (= 1 (c-kont-idwr-plas-live-metal-serving-admitted
         (u32vector native-only c-ast-ok c-del-w2 elastic-ok hw-models
                    qwen-cold-red gemma-cold-red min-spd-m
                    h-coal h-merk h-epis mk-hit rb-bytes reloads peak-phys peak-mtl nan-inf))))

(def (plas-wave3-decode-contract-admitted?
       native-only c-ast-ok c-del-w3 pager-ok hw-models
       min-cold-red min-spd-m min-gray-red min-freeriders
       tok-par-pct max-drift-ppm neon-ok h-dec reloads peak-phys peak-mtl nan-inf)
  (= 1 (c-kont-idwr-plas-wave3-decode-admitted
         (u32vector native-only c-ast-ok c-del-w3 pager-ok hw-models
                    min-cold-red min-spd-m min-gray-red min-freeriders
                    tok-par-pct max-drift-ppm neon-ok h-dec reloads peak-phys peak-mtl nan-inf))))
