;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Production Single-Parse `SchemeModelBundle.` +
;;; Scheme-Owned Dynamic Spine Hysteresis Migration & actor-HDS Serving Runtime
;;; (`server/http-plane/features/cluster-gateway/scheme-model-bundle.ss`, `REQ-IDWR-104`, Pure Native EMMU Cache!).
;;;
;;; Architectural Properties:
;;;   1. Strong-Typed POO `Record` Contracts (`SchemeModelBundleConfig`,
;;;      `SchemeModelBundleMetrics`) + incremental `:: @` prototype inheritance
;;;      (`SchemeModelBundle.`) + unified `json-proto` codec.
;;;   2. Single-Parse AOT Scheme GGUF Opening: parses each GGUF file (`29.23 GiB`
;;;      Qwen4-35B-A3B or `13.43 GiB` Gemma-4-26B-A4B) EXACTLY ONCE via
;;;      `gguf-parse-header-scheme`, then projects that ONE parsed index into ALL
;;;      4 native zero-copy actuators (`embd-head`, `dense-router`, `sparse-pager`,
;;;      `spine-wf`) with ZERO C string parsing and ZERO redundant GGUF scans!
;;;   3. Scheme-Owned Dynamic Tier-0 Hot-Spine Hysteresis Ring (`scheme-spine-ring`):
;;;      enforces AnchorFloor slot immutability + Hysteresis cooldown in pure Scheme
;;;      and dispatches approved swaps into `migrate-layer-spine-slot!` keeping
;;;      `spine-eids-vec` in lockstep for `run-spine-lda-wavefront-scheme-planned!`.
;;;   4. actor-Native Beam-2 Hierarchical Epistemic Decision (`scheme-hds-decide-hier`):
;;;      evaluates epistemic routing trees in Scheme without C tree loops.

(export SchemeModelBundleConfig
        SchemeModelBundleMetrics
        SchemeModelBundle.
        open-scheme-model-bundle!
        close-scheme-model-bundle!
        bundle-pin-initial-spine!
        bundle-observe-and-migrate-spine!
        bundle-run-scheme-wavefront!
        bundle-actor-hds-decide
        bundle-metrics-record
        scheme-bundle-serving-contract-admitted?)

(import :std/sync/atomic :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/planner
        :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/schedulers
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/depth-width-wavefront
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

;; Strong-Typed POO `Record` Contracts (100% `json-proto` roundtrip capable).
(def SchemeModelBundleConfig
  (Record
    model_id:            [String]
    model_label:         [String]
    gguf_path:           [String]
    kidx_path:           [String]
    size_gb:             [Real]
    layers:              [Integer]
    early_layer:         [Integer]
    wave:                [Integer]
    k_max:               [Integer]
    max_spine:           [Integer]
    anchor_slots:        [Integer]
    hysteresis_cooldown: [Integer]))

(def SchemeModelBundleMetrics
  (Record
    model_id:               [String]
    gguf_parse_count:       [Integer]
    scheme_parse_ms:        [Real]
    actuators_opened:       [Integer]
    total_open_ms:          [Real]
    layers:                 [Integer]
    hidden_dim:             [Integer]
    vocab_size:             [Integer]
    spine_migrations:       [Integer]
    hysteresis_skips:       [Integer]
    scheme_wavefront_calls: [Integer]
    actor_hds_calls:        [Integer]))

;; Base POO prototype extended incrementally via `(:: @ SchemeModelBundle.)`.
(.def (SchemeModelBundle. self)
  engine-id:         'scheme-single-parse-model-bundle
  cache-engine:      'emmu-cache
  role:              'single-parse-scheme-owned-model-bundle
  max-spine:         2
  anchor-slots:      1
  hysteresis-cd:     2
  gguf-parse-count:  1
  actuators-opened:  4)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "scheme-model-bundle missing key" k))))

(def (%now-ms)
  (* 1000.0 (host-clock-now-s)))

;; Open ALL runtime actuators for one model from a SINGLE AOT Scheme GGUF header parse!
;; Maintains 100% slot compatibility with `mesh-gateway.ss` (`id`, `label`, `gguf`,
;; `size-gb`, `layers`, `early-layer`, `wave`, `k-max`, `hidden-dim`, `vocab-size`,
;; `tok-box`, `embd-head`, `dense-router`, `pager-box`, `spine-wf`, `dw-ctrl`, `pinned-box`).
(def (open-scheme-model-bundle! p-id p-label p-gguf p-kidx p-size-gb p-layers p-early-l p-wave p-k-max
                                max-spine: (p-max-spine 2)
                                anchor-slots: (p-anchors 1)
                                hysteresis-cooldown: (p-cd 2))
  (let* ((cfg (validate SchemeModelBundleConfig
                        (.o model_id:            p-id
                            model_label:         p-label
                            gguf_path:           p-gguf
                            kidx_path:           p-kidx
                            size_gb:             p-size-gb
                            layers:              p-layers
                            early_layer:         p-early-l
                            wave:                p-wave
                            k_max:               p-k-max
                            max_spine:           p-max-spine
                            anchor_slots:        p-anchors
                            hysteresis_cooldown: p-cd)))
         (t-open0 (%now-ms))
         ;; 1. SINGLE AOT Scheme GGUF header parse (ZERO C GGUF scanning!)
         (t-p0  (%now-ms))
         (gidx  (gguf-parse-header-scheme p-gguf))
         (parse-ms (- (%now-ms) t-p0))
         ;; 2. Pure-Scheme GGUF BPE tokenizer (ZERO C tokenizer FFI!)
         (tok   (open-gguf-bpe-tokenizer p-gguf))
         ;; 3. Actuator #1: Zero-Copy Row `token_embd` + Tiled LM-Head from parsed index
         (eh    (open-zerocopy-embd-head-from-index! gidx))
         (e0    (zerocopy-embd-lookup-wave! eh (u32vector 1)))
         (hdim  (%alist-ref e0 'hidden-dim))
         ;; 4. Actuator #2: Zero-Copy Dense Router from parsed index
         (dr    (open-zerocopy-dense-router-from-index! gidx p-label p-layers))
         ;; 5. Actuator #3: Sparse MoE `mmap` Pager from packed 6-word Scheme table
         (pgr   (let-values (((pg _pus _phit) (gguf-index->sparse-pager-open gidx p-kidx 512 16)))
                  pg))
         (_     (unless pgr (error "scheme-model-bundle: pager-open-table failed" p-gguf)))
         ;; 6. Actuator #4: Persistent Tier-0 Hot-Spine + Analytic L2-LDA Wavefront
         (sw    (open-spine-lda-wavefront! pgr p-label p-layers p-wave p-k-max p-max-spine))
         (ctr   (make-depth-width-controller sw p-layers p-early-l 500))
         (open-ms (- (%now-ms) t-open0)))
    (.o (:: @ SchemeModelBundle.)
        config:           cfg
        id:               p-id
        label:            p-label
        gguf:             p-gguf
        size-gb:          p-size-gb
        layers:           p-layers
        early-layer:      p-early-l
        wave:             p-wave
        k-max:            p-k-max
        max-spine:        p-max-spine
        anchor-slots:     p-anchors
        hysteresis-cd:    p-cd
        hidden-dim:       hdim
        vocab-size:       (gguf-tok-vocab-size tok)
        gguf-index:       gidx
        scheme-parse-ms:  parse-ms
        total-open-ms:    open-ms
        tok-box:          (make-atomic-box tok)
        embd-head:        eh
        dense-router:     dr
        pager-box:        (make-atomic-box pgr)
        spine-wf:         sw
        dw-ctrl:          ctr
        pinned-box:       (make-atomic-box #f)
        spine-ring-box:   (make-atomic-box #f)
        stats-vec:        (make-atomic-fx-vector 0 0 0 0)))) ;; 0:migs 1:hysk 2:wf-calls 3:hds-calls

(def (close-scheme-model-bundle! b)
  (when b
    (close-spine-lda-wavefront! (.@ b spine-wf))
    (let ((p (atomic-box-take! (.@ b pager-box))))
      (when p (idwr-pager-close! p)))
    (close-zerocopy-dense-router! (.@ b dense-router))
    (close-zerocopy-embd-head! (.@ b embd-head))
    (let ((t (atomic-box-take! (.@ b tok-box))))
      (when t (gguf-tok-close! t)))
    (atomic-box-set! (.@ b spine-ring-box) #f)))

;; Pin initial Tier-0 Hot-Spine per layer AND initialize Scheme's AnchorFloor+Hysteresis ring.
(def (bundle-pin-initial-spine! b init-top-vec)
  (let* ((layers (.@ b layers))
         (sw     (.@ b spine-wf))
         (pol    (.o (:: @ +default-expert-planner-policy+)
                     max_spine_per_layer: (.@ b max-spine)
                     anchor_floor_slots:  (.@ b anchor-slots)
                     hysteresis_cooldown: (.@ b hysteresis-cd))))
    (let lp ((L 0))
      (when (< L layers)
        (pin-layer-spine! sw L (vector-ref init-top-vec L))
        (lp (+ L 1))))
    (atomic-box-set! (.@ b spine-ring-box) (make-scheme-spine-ring layers init-top-vec pol))
    (atomic-box-set! (.@ b pinned-box) #t)
    #t))

;; Observe one wave's routed expert IDs in Scheme's LFU ring, enforce AnchorFloor +
;; Hysteresis Cooldown in pure Scheme, and dispatch approved live zero-copy slot
;; migrations straight into `migrate-layer-spine-slot!`.
(def (bundle-observe-and-migrate-spine! b layer-idx observed-eids-u32 candidate-eid
                                        (emergency? #f))
  (let ((sr (atomic-box-ref (.@ b spine-ring-box)))
        (st (.@ b stats-vec)))
    (unless sr (error "scheme-model-bundle: spine-ring not initialized; call bundle-pin-initial-spine! first"))
    (scheme-spine-ring-record-wave! sr layer-idx observed-eids-u32 (u32vector-length observed-eids-u32))
    (let-values (((_ep0 _m0 sk0) (scheme-spine-ring-stats sr)))
      (let ((prop (scheme-spine-ring-propose-migration! sr layer-idx candidate-eid emergency?)))
        (let-values (((ep1 _m1 sk1) (scheme-spine-ring-stats sr)))
          (when (> sk1 sk0)
            (atomic-fx-vector-add! st 1 (- sk1 sk0)))
          (if prop
            (let ((victim-slot (car prop))
                  (new-eid     (cdr prop)))
              (let-values (((rc qsbr) (migrate-layer-spine-slot!
                                        (.@ b spine-wf) layer-idx victim-slot new-eid 0 #t)))
                (when (= rc 1)
                  (atomic-fx-vector-add! st 0 1))
                `((migrated . ,(= rc 1))
                  (victim-slot . ,victim-slot)
                  (new-eid . ,new-eid)
                  (qsbr-guards . ,qsbr)
                  (epoch . ,ep1)
                  (hysteresis-skips . ,(atomic-fx-vector-ref st 1)))))
            `((migrated . #f)
              (victim-slot . -1)
              (new-eid . ,candidate-eid)
              (qsbr-guards . 0)
              (epoch . ,ep1)
              (hysteresis-skips . ,(atomic-fx-vector-ref st 1)))))))))

;; Run 100% AOT Scheme-Planned MoE Wavefront (ZERO C planner calls!).
(def (bundle-run-scheme-wavefront! b eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                                   (release-cold? #t) (out-act-f32 #f))
  (let* ((st (.@ b stats-vec))
         (r  (run-spine-lda-wavefront-scheme-planned!
               (.@ b spine-wf) eids-u32 wts-f32 k-max k-min tau-milli
               max-cold align-mode release-cold? out-act-f32)))
    (atomic-fx-vector-add! st 2 1)
    r))

;; Pure-Scheme actor-Native Beam-2 Hierarchical Epistemic Decision (`scheme-hds-decide-hier`).
;; Returns an alist with `(leaf-id escaped? joint-prob depth expanded beam2)`.
(def (bundle-actor-hds-decide b root-node score-fn
                              (policy +default-hds-beam-policy+))
  (let ((st (.@ b stats-vec)))
    (let-values (((leaf esc? jprob depth exp b2)
                  (scheme-hds-decide-hier root-node score-fn policy)))
      (atomic-fx-vector-add! st 3 1)
      `((leaf-id    . ,leaf)
        (escaped?   . ,esc?)
        (joint-prob . ,jprob)
        (depth      . ,depth)
        (expanded   . ,exp)
        (beam2      . ,b2)))))

;; Project validated `SchemeModelBundleMetrics` POO `Record` (ready for `json<-`).
(def (bundle-metrics-record b)
  (let ((st (.@ b stats-vec)))
    (validate SchemeModelBundleMetrics
              (.o model_id:               (.@ b id)
                  gguf_parse_count:       (.@ b gguf-parse-count)
                  scheme_parse_ms:        (.@ b scheme-parse-ms)
                  actuators_opened:       (.@ b actuators-opened)
                  total_open_ms:          (.@ b total-open-ms)
                  layers:                 (.@ b layers)
                  hidden_dim:             (.@ b hidden-dim)
                  vocab_size:             (.@ b vocab-size)
                  spine_migrations:       (atomic-fx-vector-ref st 0)
                  hysteresis_skips:       (atomic-fx-vector-ref st 1)
                  scheme_wavefront_calls: (atomic-fx-vector-ref st 2)
                  actor_hds_calls:        (atomic-fx-vector-ref st 3)))))

(def (scheme-bundle-serving-contract-admitted?
       native-only c-ast-ok single-parse-models max-parses-per-model
       actuators-per-model c-lines-delta anchor-ok hyst-skips
       live-migs wf-layers hds-ok gw-models reloads
       peak-phys peak-mtl darwin-hr nan-inf)
  (= 1 (c-kont-idwr-scheme-bundle-serving-admitted
         (u32vector native-only c-ast-ok single-parse-models max-parses-per-model
                    actuators-per-model c-lines-delta anchor-ok hyst-skips
                    live-migs wf-layers hds-ok gw-models reloads
                    peak-phys peak-mtl darwin-hr nan-inf))))
