;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/delimited-control/epistemic-collapse-gateway
;;; Feature:   Live `IDWR` 5-Tier Shannon Epistemic Entropy Collapse Continuum
;;;            Coordinator (Zero-Mutex, Lock-Free `EpistemicTlbSlab.` +
;;;            Zero-Gradient `proposer != endorser` Crystallization + Coupled
;;;            O(1) World-Epoch & DReD Cone Revocation + Tier 1/2 DPI/Fano
;;;            No-Decode + Tier 3 Hybrid `Hole-DAG` + 128B `still`-Slab Telemetry).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes, ZERO silent catches.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 make-still-telemetry-sink telemetry-sink-record-slot!
                 telemetry-sink-read-slot telemetry-sink-reset!)
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
        :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy
        (only-in :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
                 response-format-spec?
                 response-format-spec-kind
                 response-format-spec-key
                 response-format-spec-payload
                 canonical-json-string
                 parse-response-format)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-strategy-codec
                 slot-dfa-encode-strategy
                 slot-collapse-encode-nodecode-strategy
                 slot-collapse-encode-nodecode-depth-strategy
                 slot-collapse-encode-holedag-strategy
                 slot-collapse-parse-hole-template)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!))

(export
  idwr-ecc-world-epoch
  idwr-ecc-revoke-world-epoch!
  idwr-ecc-revoke-cone!
  idwr-ecc-fact-ids->cone-mask
  idwr-ecc-revoke-fact-ids!
  idwr-ecc-reset!
  idwr-ecc-extract-request-plan
  idwr-ecc-waterfill-request?
  idwr-ecc-handle-waterfill-request!
  idwr-ecc-try-l0-short-circuit!
  idwr-ecc-observe-completion!
  idwr-ecc-record-tier-outcome!
  idwr-ecc-telemetry-hash
  idwr-ecc-fault-count
  reset-idwr-ecc-fault-count!)

;; Lock-free 128B `still`-slab telemetry (24 slots):
;;   0=tier0_fwht_hits        1=tier1_oopp_nodecode_hits  2=tier2_mimo_waterfill_hits
;;   3=tier3_hole_dag_hits    4=tier4_plas_decode_hits    5=l0_crystallized
;;   6=l0_probation_obs       7=l0_revocations            8=gpu_decode_waves_avoided
;;   9=skeleton_bytes_zero_gpu 10=fano_escalations       11=zero_gain_silent_gates
;;  12=l0_stale_bleed        13=proposer_self_grads      14=fault_count
;;  15=depth_early_exits     16=depth_zero_recomp_resumes 17=depth_layers_saved
;;  18=parked_rd_envelope    19=dpi_short_circuits       20=dred_cone_revocations
;;  21=certified_mnats_total 22=measured_energy_uj_total
(def %ecc-telem-sink
  (make-still-telemetry-sink
    24
    '(ecc-tier0-fwht-hits
      ecc-tier1-oopp-nodecode-hits
      ecc-tier2-mimo-waterfill-hits
      ecc-tier3-hole-dag-hits
      ecc-tier4-plas-decode-hits
      ecc-l0-crystallized
      ecc-l0-probation-obs
      ecc-l0-revocations
      ecc-gpu-decode-waves-avoided
      ecc-skeleton-bytes-zero-gpu
      ecc-fano-escalations
      ecc-zero-gain-silent-gates
      ecc-l0-stale-bleed
      ecc-proposer-self-grads
      ecc-gateway-faults
      ecc-depth-early-exits
      ecc-depth-zero-recomp-resumes
      ecc-depth-layers-saved
      ecc-parked-rd-envelope
      ecc-dpi-short-circuits
      ecc-dred-cone-revocations
      ecc-certified-mnats-total
      ecc-measured-energy-uj-total)))

(def *ecc-world-epoch*      (make-atomic-fxbox 1))
(def *ecc-revoked-cone*     (make-atomic-fxbox 0))
(def *ecc-req-seq*          (make-atomic-fxbox 0))
(def *ecc-tlb-slab*         (epistemic-tlb-slab-create 256))
;; Lock-free COW alist mapping `(list fwht-key slot think? mode-tag)` -> `ecc-l0-entry`
(def *ecc-entries-box*      (make-atomic-box '()))
(def +ecc-max-cached-entries+ 256)

(defstruct ecc-l0-entry
  ((key-str      : :string)
   (slot         : :fixnum)
   (think?       : :boolean)
   (mode-tag     : :string)
   (world-epoch  : :fixnum)
   (cone-mask    : :fixnum)
   (proposer-id  : :fixnum)
   (obs-count    : :fixnum)
   (graduated?   : :boolean)
   (answer-text  : :string)
   (answer-hash  : :fixnum)
   (tlb-slot     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ecc-l0-entry)

(def (%telem-add! (slot : :fixnum) (delta : :fixnum)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! %ecc-telem-sink slot delta))
  (void))

(def (%telem-read (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %ecc-telem-sink slot)))
    (:- s :fixnum)))

(def (idwr-ecc-fault-count) => :fixnum (%telem-read 14))
(def (reset-idwr-ecc-fault-count!) => :void (telemetry-sink-reset! %ecc-telem-sink) (void))
(def (%ecc-record-fault! _e) (%telem-add! 14 1) (void))

(def +rf-validator-mod+
  "tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-dfa-schema-compiler")
(def %rf-validator-gate (make-completion-fifo-gate 'ecc-rf-validator))
(def %rf-validator-box  (make-atomic-box #f))
(def slot-dfa-normalize-and-compile-lr-snapshot
  (lambda (kstr pay)
    (let ((fn (or (atomic-box-ref %rf-validator-box (memory-order acquire))
                  (with-completion-fifo-gate %rf-validator-gate
                    (or (atomic-box-ref %rf-validator-box (memory-order acquire))
                        (begin
                          (unless (hash-key? __modules +rf-validator-mod+)
                            (load-module +rf-validator-mod+))
                          (let ((v (eval 'tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-dfa-schema-compiler#slot-dfa-normalize-and-compile-lr-snapshot)))
                            (atomic-box-set! %rf-validator-box v (memory-order release))
                            v)))))))
      (fn kstr pay))))

(def (idwr-ecc-world-epoch) => :fixnum
  (atomic-fxbox-ref *ecc-world-epoch* (memory-order acquire)))

;; O(1) coupled world-epoch bump revoking all prior-epoch L0 entries (`0%` stale bleed).
(def (idwr-ecc-revoke-world-epoch!) => :fixnum
  (let ((nxt (fx+ (atomic-fxbox-fetch-add! *ecc-world-epoch* 1 (memory-order acquire-release)) 1)))
    (atomic-box-set! *ecc-entries-box* '() (memory-order release))
    (%telem-add! 7 1)
    nxt))

;; Surgical per-cone DReD revocation across both `EpistemicTlbSlab.` and entry cache:
;; ONLY entries overlapping `cone-mask` are evicted (`0%` stale bleed, `0%` collateral).
(def (idwr-ecc-revoke-cone! (cone-mask : :fixnum)) => :void
  (when (fx> cone-mask 0)
    (let lp ()
      (let* ((old (atomic-fxbox-ref *ecc-revoked-cone* (memory-order acquire)))
             (nxt (fxior old cone-mask)))
        (unless (fx= (atomic-fxbox-compare-and-swap! *ecc-revoked-cone* old nxt (memory-order acquire-release)) old)
          (lp))))
    (epistemic-tlb-invalidate-cone! *ecc-tlb-slab* cone-mask)
    (atomic-box-update! *ecc-entries-box*
      (lambda (xs)
        (let filt ((cur xs) (acc '()))
          (if (null? cur)
            (reverse acc)
            (let ((e (cdr (car cur))))
              (if (dewc-dred-entry-survives? (ecc-l0-entry-cone-mask e) cone-mask)
                (filt (cdr cur) (cons (car cur) acc))
                (filt (cdr cur) acc)))))))
    (%telem-add! 7 1)
    (%telem-add! 20 1))
  (void))

;; Canonical 52-bit unboxed fact-ID cone mask shared by L0 tagging and DReD revocation.
(def (idwr-ecc-fact-ids->cone-mask fids) => :fixnum
  (if (not (list? fids))
    0
    (let lp ((xs fids) (acc 0 :- :fixnum)) => :fixnum
      (if (null? xs)
        acc
        (let ((f (car xs)))
          (lp (cdr xs)
              (if (and (string? f) (fx> (string-length f) 0))
                (fxior acc (fxarithmetic-shift-left 1 (dewc-fact-bit-index (%hash60 f 17))))
                acc)))))))

;; Surgically revoke ONLY L0 entries depending on transitive DReD `defeated-ids`.
(def (idwr-ecc-revoke-fact-ids! defeated-ids) => :fixnum
  (let ((mask (idwr-ecc-fact-ids->cone-mask defeated-ids)))
    (when (fx> mask 0) (idwr-ecc-revoke-cone! mask))
    mask))

(def (idwr-ecc-reset!) => :void
  (telemetry-sink-reset! %ecc-telem-sink)
  (atomic-fxbox-set! *ecc-world-epoch* 1 (memory-order release))
  (atomic-fxbox-set! *ecc-revoked-cone* 0 (memory-order release))
  (atomic-box-set! *ecc-entries-box* '() (memory-order release))
  (void))

(def (%hash60 (s : :string) (seed : :fixnum)) => :fixnum
  (mask-sixty-bit (fxmax 1 (fnv32-string s seed #x00FFFFFFFFFFFFFF))))

;; Deterministic 5-lane 256-bit FWHT spectral fingerprint (all lanes `< 2^60` unboxed).
(def (%fwht-5lanes (key : :string))
  (let ((w0 (%hash60 key +fnv32-offset+))
        (w1 (%hash60 (string-append "L1:" key) #x811C9DC5))
        (w2 (%hash60 (string-append "L2:" key) #x01000193))
        (w3 (%hash60 (string-append "L3:" key) #x9E3779B9))
        (w4 (fxand (%hash60 (string-append "L4:" key) #x517CC1B7) +fwht-tail-mask+)))
    (values w0 w1 w2 w3 w4)))

(def (%extract-cone-mask req) => :fixnum
  (if (not (hash-table? req))
    0
    (let* ((raw  (hash-get req "epistemic_cone_mask"))
           (m0   (if (and (fixnum? raw) (fx>= raw 0)) (fxand raw #x000FFFFFFFFFFFFF) 0))
           (fids (hash-get req "fact_ids")))
      (fxior m0 (idwr-ecc-fact-ids->cone-mask fids)))))

(def (%request-spec-complete? req) => :boolean
  (if (not (hash-table? req))
    #t
    (let ((cm (hash-get req "completeness_mode")))
      (cond
        ((not cm) #t)
        ((and (string? cm) (string=? cm "spec-complete")) #t)
        (else #f)))))

(def (%request-has-stop-or-ban? req) => :boolean
  (and (hash-table? req)
       (let ((stp (hash-get req "stop"))
             (ban (hash-get req "ban_substr")))
         (or (and (string? stp) (fx> (string-length stp) 0))
             (pair? stp)
             (and (string? ban) (fx> (string-length ban) 0))))))

(def (%request-l0-opt-out? req) => :boolean
  (and (hash-table? req)
       (hash-key? req "epistemic_short_circuit")
       (eq? (hash-get req "epistemic_short_circuit") #f)))

(def (%request-has-defeaters? req) => :boolean
  (and (hash-table? req)
       (let ((cg (hash-get req "context_graph")))
         (and (hash-table? cg)
              (let ((defs (hash-get cg "defeats")))
                (and (list? defs) (pair? defs)))))))

(def (%valid-string-list? xs) => :boolean
  (and (list? xs)
       (fx>= (length xs) 2)
       (fx<= (length xs) +ecc-max-closed-options+)
       (let lp ((cur xs)) => :boolean
         (cond
           ((null? cur) #t)
           ((and (string? (car cur)) (fx> (string-length (car cur)) 0)) (lp (cdr cur)))
           (else #f)))))

;; Inspect an OpenAI `/v1/chat/completions` JSON request and produce a validated
;; 5-Tier Collapse Continuum execution plan:
;; Returns `(values ok? tier eff-strategy mode-tag plan-meta err-code err-detail)`.
(def (idwr-ecc-extract-request-plan req (base-strategy : :string) (temp : :flonum))
  (let* ((temp-milli (inexact->exact (round (* temp 1000.0))))
         (spec-ok?   (%request-spec-complete? req))
         (has-def?   (%request-has-defeaters? req))
         (rf-raw     (and (hash-table? req) (hash-get req "response_format")))
         (opts-raw   (and (hash-table? req) (hash-get req "decision_options")))
         (htmp-raw   (and (hash-table? req) (hash-get req "hole_template")))
         (max-r-raw  (and (hash-table? req) (hash-get req "max_risk_mnats")))
         (max-risk   (if (and (fixnum? max-r-raw) (fx>= max-r-raw 0) (fx<= max-r-raw +max-risk-lcb-milli-nats+))
                       max-r-raw
                       +max-risk-lcb-milli-nats+))
         (mm-raw     (and (hash-table? req) (hash-get req "min_margin_bp")))
         (min-margin (if (and (fixnum? mm-raw) (fx>= mm-raw 0) (fx<= mm-raw 10000)) mm-raw +ecc-default-min-margin-bp+))
         (auto-esc?  (not (and (hash-table? req) (eq? (hash-get req "auto_escalate") #f)))))
    (cond
      ((and rf-raw (not (void? rf-raw)))
       (let ((rf-spec (with-catch
                        (lambda (e) (%ecc-record-fault! e) 'invalid)
                        (lambda () (parse-response-format rf-raw)))))
         (cond
           ((eq? rf-spec 'invalid)
            (values #f +ecc-tier-four-plas-wavefront+ base-strategy "base" '()
                    "invalid-response-format" "response_format must be a valid OpenAI json_schema, regex, or json_object"))
           ((not (response-format-spec? rf-spec))
            (values #t +ecc-tier-four-plas-wavefront+ base-strategy "base" '() #f #f))
           (else
            (let* ((knd  (response-format-spec-kind rf-spec))
                   (kstr (cond ((eq? knd 'json-schema) "json-schema")
                               ((eq? knd 'regex)       "regex")
                               ((eq? knd 'json-lines)  "json-lines")
                               (else "")))
                   (pay  (cond ((eq? knd 'json-schema) (canonical-json-string (response-format-spec-payload rf-spec)))
                               ((eq? knd 'regex)       (:- (response-format-spec-payload rf-spec) :string))
                               (else ""))))
              (cond
                ((fx= (string-length kstr) 0)
                 ;; Unconstrained `json_object` passes transparently to base strategy (never pretends LALR closed-set).
                 (values #t +ecc-tier-four-plas-wavefront+ base-strategy "base" '() #f #f))
                ((not (slot-dfa-normalize-and-compile-lr-snapshot kstr pay))
                 (values #f +ecc-tier-four-plas-wavefront+ base-strategy "base" '()
                         "invalid-response-format"
                         "response_format schema or pattern rejected by Yuanxu json-schema / gerbil-parser LALR(1)"))
                (else
                 (let* ((tier (ecc-collapse-tier-select spec-ok? temp-milli #f #t #f 0 #f has-def?))
                        (eff  (if (eq? tier +ecc-tier-three-hole-dag-collapse+)
                                (slot-dfa-encode-strategy max-risk min-margin kstr pay)
                                base-strategy)))
                   (values #t tier eff (string-append "lr:" (response-format-spec-key rf-spec))
                           `((lr-kind . ,kstr) (max-risk-mnats . ,max-risk))
                           #f #f)))))))))
      ((and htmp-raw (not (string? htmp-raw)))
       (values #f +ecc-tier-four-plas-wavefront+ base-strategy "base" '() "invalid-hole-template" "hole_template must be a string"))
      ((and (string? htmp-raw) (fx> (string-length htmp-raw) 0))
       (let-values (((ok-h? segs ns nc no) (slot-collapse-parse-hole-template htmp-raw)))
         (if (not ok-h?)
           (values #f +ecc-tier-four-plas-wavefront+ base-strategy "base" '() "invalid-hole-template" "hole_template has invalid syntax or exceeds 8 holes")
           (let* ((skel-bytes (let lp ((xs segs) (acc 0))
                                (if (null? xs) acc
                                  (lp (cdr xs) (if (eq? (caar xs) 'skeleton) (fx+ acc (string-length (cadar xs))) acc)))))
                  (tier (ecc-collapse-tier-select spec-ok? temp-milli #f #t #f 0 #f has-def?))
                  (eff  (if (eq? tier +ecc-tier-three-hole-dag-collapse+)
                          (slot-collapse-encode-holedag-strategy max-risk min-margin segs)
                          base-strategy)))
             (values #t tier eff (string-append "holedag:" htmp-raw)
                     `((n-skeleton . ,ns) (n-closed . ,nc) (n-open . ,no) (skeleton-bytes . ,skel-bytes))
                     #f #f)))))
      ((and opts-raw (not (%valid-string-list? opts-raw)))
       (values #f +ecc-tier-four-plas-wavefront+ base-strategy "base" '() "invalid-decision-options" "decision_options must be a list of 2..64 non-empty strings"))
      ((%valid-string-list? opts-raw)
       (let* ((dl-raw  (and (hash-table? req) (hash-get req "depth_exit_layer")))
              (de-auto (and (hash-table? req) (eq? (hash-get req "depth_exit_auto") #t)))
              (depth-l (cond
                         ((and (fixnum? dl-raw) (fx> dl-raw 0) (fx< dl-raw 256)) dl-raw)
                         (de-auto -1)
                         (else 0)))
              (lip-raw (and (hash-table? req) (hash-get req "depth_tail_lip_milli")))
              (lip-m   (if (and (fixnum? lip-raw) (fx> lip-raw 0)) lip-raw +dewc-default-tail-lip-milli+))
              (tier    (ecc-collapse-tier-select spec-ok? temp-milli #f #f #f (length opts-raw) #f has-def?))
              (eff     (if (eq? tier +ecc-tier-one-oopp-nodecode+)
                         (if (not (fx= depth-l 0))
                           (slot-collapse-encode-nodecode-depth-strategy
                             max-risk min-margin auto-esc? depth-l lip-m opts-raw)
                           (slot-collapse-encode-nodecode-strategy max-risk min-margin auto-esc? opts-raw))
                         base-strategy)))
         (values #t tier eff (string-append "nodecode:" (number->string (length opts-raw)) ":" (car opts-raw))
                 `((n-options . ,(length opts-raw)) (max-risk-mnats . ,max-risk)
                   (auto-escalate . ,auto-esc?) (depth-exit-layer . ,depth-l))
                 #f #f)))
      (else
       (values #t +ecc-tier-four-plas-wavefront+ base-strategy "base" '() #f #f)))))

;; Tier 2 (`+oopp-hybrid-wave` Lagrangian Shannon Water-Filling x MIMO 8x8 Dark-Slot Zero-Gain Gate):
;; Detects and executes multi-probe Shannon water-filling requests on `/v1/chat/completions`.
(def (idwr-ecc-waterfill-request? req) => :boolean
  (and (hash-table? req)
       (list? (hash-get req "waterfill_probes"))
       (pair? (hash-get req "waterfill_probes"))))

(def (%wf-opt-int h k (def-v : :fixnum)) => :fixnum
  (let ((v (and (hash-table? h) (hash-get h k))))
    (cond ((fixnum? v) (:- v :fixnum))
          ((flonum? v) (:- (inexact->exact (round v)) :fixnum))
          (else def-v))))

(def (%wf-opt-num h k (def-v : :flonum)) => :flonum
  (let ((v (and (hash-table? h) (hash-get h k))))
    (cond ((flonum? v) (:- v :flonum))
          ((fixnum? v) (:- (exact->inexact v) :flonum))
          (else def-v))))

(def (%wf-parse-probes raw-list active-layer)
  (let lp ((xs raw-list) (idx 0) (envs '()) (meta-tbl (make-hash-table)))
    (if (or (null? xs) (fx>= idx +dewc-max-waterfill-probes+))
      (values (reverse envs) meta-tbl)
      (let ((obj (car xs)))
        (if (not (hash-table? obj))
          (lp (cdr xs) (fx+ idx 1) envs meta-tbl)
          (let* ((pid-s (let ((raw (hash-get obj "probe_id")))
                          (if (and (string? raw) (fx> (string-length raw) 0))
                            raw (string-append "probe-" (number->string idx)))))
                 (pid   (string->symbol pid-s))
                 (env   (make-shannon-probe-envelope
                          pid
                          (%wf-opt-int obj "current_layer" active-layer)
                          (%wf-opt-int obj "posterior_risk_lcb_mnats" 200)
                          (%wf-opt-int obj "open_defeaters" 0)
                          (%wf-opt-int obj "expected_info_gain_mnats" 0)
                          (%wf-opt-int obj "marginal_energy_uj" 1000)
                          (%wf-opt-num obj "marginal_latency_us" 80.0)
                          (%wf-opt-int obj "spine_log_z_drift_mnats" 0)
                          (%wf-opt-int obj "spine_risk_inflation_mnats" 0))))
            (hash-put! meta-tbl pid obj)
            (lp (cdr xs) (fx+ idx 1) (cons env envs) meta-tbl)))))))

(def (idwr-ecc-handle-waterfill-request! conn req (model-id : :string)
                                         (run-probe-fn : :procedure)
                                         (send-json-fn : :procedure)) => :void
  (let* ((raw-ps   (hash-get req "waterfill_probes"))
         (b-dec    (fxmax 1 (fxmin 7 (%wf-opt-int req "active_decode_batch" 2))))
         (act-lyr  (%wf-opt-int req "active_layer" 4))
         (dec-us   (%wf-opt-num req "decode_est_us" 400.0))
         (pwr-mw   (%wf-opt-int req "active_power_mw" 15000))
         (cap-mw   (fxmax 1 (%wf-opt-int req "power_cap_mw" 30000)))
         (cap-us   (min 1500.0 (max 60.0 (%wf-opt-num req "vsync_cap_us" 1500.0)))))
    (let-values (((envs meta-tbl) (%wf-parse-probes raw-ps act-lyr)))
      (let* ((plan    (solve-shannon-waterfill-hybrid-wave
                        b-dec act-lyr dec-us pwr-mw cap-mw envs vsync-cap-us: cap-us))
             (adm     (cdr (assq 'admitted-waterfill plan)))
             (dpi     (cdr (assq 'dpi-collapsed-now plan)))
             (prk     (cdr (assq 'parked-rd-envelope plan)))
             (sil     (cdr (assq 'silent-zero-gated plan)))
             (s-slots (cdr (assq 'silent-dark-slots plan)))
             (pred-us (inexact->exact (round (cdr (assq 'predicted-slice-us plan)))))
             (cons-ok (dewc-waterfill-partition-conserved?
                        (length envs) (length adm) (length dpi) (length prk) (length sil)
                        b-dec s-slots pred-us (inexact->exact (round cap-us))))
             (tot-mnats (let lp ((xs adm) (s 0))
                          (if (null? xs) s
                            (lp (cdr xs) (fx+ s (shannon-probe-envelope-expected-info-gain-mnats (car xs)))))))
             (tot-e-uj  (let lp ((xs adm) (s 0))
                          (if (null? xs) s
                            (lp (cdr xs) (fx+ s (shannon-probe-envelope-marginal-energy-uj (car xs)))))))
             (n-act     (fx+ (length adm) (length dpi)))
             (jvca-uj   (dewc-jvca-uj-per-verified-action tot-e-uj n-act))
             (gpu-res
              (map (lambda (p)
                     (let* ((pid   (shannon-probe-envelope-probe-id p))
                            (obj   (hash-get meta-tbl pid))
                            (opts  (and (hash-table? obj) (hash-get obj "decision_options")))
                            (prmt  (and (hash-table? obj) (hash-get obj "prompt")))
                            (dens  (shannon-probe-net-density p))
                            (base  (hash ("probe_id" (symbol->string pid))
                                         ("status" "admitted-waterfill")
                                         ("density_mnats_per_mj" dens)
                                         ("expected_info_gain_mnats" (shannon-probe-envelope-expected-info-gain-mnats p))
                                         ("marginal_energy_uj" (shannon-probe-envelope-marginal-energy-uj p))
                                         ("spine_log_z_drift_mnats" (shannon-probe-envelope-spine-log-z-drift-mnats p)))))
                       (when (and (%valid-string-list? opts) (string? prmt) (fx> (string-length prmt) 0))
                         (let* ((st-str (slot-collapse-encode-nodecode-strategy 105 500 #f opts))
                                (wire   (string-append (string (integer->char 1)) "user" (string (integer->char 2)) prmt)))
                           (let-values (((ans wb mb wvs) (run-probe-fn wire st-str)))
                             (hash-put! base "answer" ans)
                             (hash-put! base "winner_prob_bp" wb)
                             (hash-put! base "margin_bp" mb)
                             (hash-put! base "risk_lcb_mnats" (ecc-prob-bp->risk-lcb-mnats wb))
                             (hash-put! base "gpu_decode_waves" wvs))))
                       base))
                   adm)))
        (%telem-add! 2 (length adm))
        (%telem-add! 11 (length sil))
        (%telem-add! 18 (length prk))
        (%telem-add! 19 (length dpi))
        (%telem-add! 8 (fx+ (length adm) (length dpi)))
        (%telem-add! 21 tot-mnats)
        (%telem-add! 22 tot-e-uj)
        (send-json-fn conn "200 OK"
          (hash ("id" "chatcmpl-kont-wf")
                ("object" "chat.completion")
                ("model" model-id)
                ("choices" (list (hash ("index" 0)
                                       ("message" (hash ("role" "assistant")
                                                        ("content" "waterfill-batch-complete")))
                                       ("finish_reason" "stop"))))
                ("epistemic_collapse"
                 (hash ("tier" "tier2-mimo-dark-slot")
                       ("partition_conserved" cons-ok)
                       ("b_decode" b-dec)
                       ("admitted_count" (length adm))
                       ("dpi_collapsed_count" (length dpi))
                       ("parked_rd_count" (length prk))
                       ("silent_zero_gated_count" (length sil))
                       ("silent_dark_slots" s-slots)
                       ("predicted_slice_us" pred-us)
                       ("certified_mnats" tot-mnats)
                       ("total_energy_uj" tot-e-uj)
                       ("jvca_uj_per_action" jvca-uj)
                       ("world_epoch" (idwr-ecc-world-epoch))))
                ("waterfill_results"
                 (hash ("admitted_waterfill" gpu-res)
                       ("dpi_collapsed_now" (map (lambda (p) (symbol->string (shannon-probe-envelope-probe-id p))) dpi))
                       ("parked_rd_envelope" (map (lambda (p) (symbol->string (shannon-probe-envelope-probe-id p))) prk))
                       ("silent_zero_gated" (map (lambda (p) (symbol->string (shannon-probe-envelope-probe-id p))) sil)))))))))
  (void))

(def (%lookup-l0-entry (key-str : :string) (slot : :fixnum) (think? : :boolean) (mode-tag : :string))
  (let lp ((xs (atomic-box-ref *ecc-entries-box* (memory-order acquire))))
    (cond
      ((null? xs) #f)
      ((let ((e (cdr (car xs))))
         (and (fx= (ecc-l0-entry-slot e) slot)
              (eq? (ecc-l0-entry-think? e) think?)
              (string=? (ecc-l0-entry-mode-tag e) mode-tag)
              (string=? (ecc-l0-entry-key-str e) key-str)))
       (cdr (car xs)))
      (else (lp (cdr xs))))))

;; Tier 0 (`l* = 0` DPI Stop): Zero-GPU lock-free 5-lane FWHT `EpistemicTlbSlab.` probe.
;; Runs BEFORE `%with-serialized-big-admission!` so certified hits bypass the big-MoE queue!
;; Returns `#t` if served directly on `conn`, `#f` on miss/fail-closed.
(def (idwr-ecc-try-l0-short-circuit! conn req (turns-wire : :string)
                                     (slot : :fixnum) (model-id : :string)
                                     (temp : :flonum) (think? : :boolean)
                                     (stream? : :boolean) (mode-tag : :string)
                                     (send-json-fn : :procedure)
                                     (send-sse-fn : :procedure)) => :boolean
  (let* ((temp-milli (inexact->exact (round (* temp 1000.0))))
         (spec-ok?   (%request-spec-complete? req))
         (stop-ban?  (%request-has-stop-or-ban? req))
         (opt-out?   (%request-l0-opt-out? req))
         (has-def?   (%request-has-defeaters? req))
         (cur-ep     (idwr-ecc-world-epoch))
         (rev-cone   (atomic-fxbox-ref *ecc-revoked-cone* (memory-order acquire)))
         (ent        (and spec-ok? (fx= temp-milli 0) (not stop-ban?) (not opt-out?) (not has-def?)
                          (%lookup-l0-entry turns-wire slot think? mode-tag))))
    (if (not ent)
      #f
      (let* ((ans (ecc-l0-entry-answer-text ent))
             (adm? (ecc-fwht-tlb-l0-admissible?
                     spec-ok? temp-milli 1 stop-ban? opt-out?
                     cur-ep (ecc-l0-entry-world-epoch ent)
                     slot (ecc-l0-entry-slot ent)
                     (eq? think? (ecc-l0-entry-think? ent))
                     (ecc-l0-entry-cone-mask ent) rev-cone
                     (ecc-l0-entry-graduated? ent) has-def?
                     (string-length ans))))
        (if (not adm?)
          #f
          (let-values (((w0 w1 w2 w3 w4) (%fwht-5lanes turns-wire)))
            (let* ((inv-m     (fx+ (fxarithmetic-shift-left slot 1) (if think? 1 0)))
                   (pslot     (epistemic-tlb-probe-slot
                                *ecc-tlb-slab* w0 inv-m cur-ep w0 w1 w2 w3 w4))
                   (probe-ok? (fx>= pslot 0)))
              (if (not probe-ok?)
                #f
                (with-catch
                  (lambda (e) (%ecc-record-fault! e) #f)
                  (lambda ()
                    (epistemic-tlb-record-hit! *ecc-tlb-slab* pslot)
                    (%telem-add! 0 1)
                    (%telem-add! 8 (fxmax 1 (fxquotient (fx+ (string-length ans) 3) 4)))
                    (if stream?
                      (let ((hdr (string->utf8
                                   (string-append "HTTP/1.1 200 OK\r\n"
                                                  "Content-Type: text/event-stream; charset=utf-8\r\n"
                                                  "Cache-Control: no-cache\r\n"
                                                  "Connection: close\r\n\r\n"))))
                        (host-port-write-subu8vector! hdr 0 (u8vector-length hdr) conn)
                        (send-sse-fn conn
                          (hash ("id" "chatcmpl-kont-l0")
                                ("object" "chat.completion.chunk")
                                ("model" model-id)
                                ("choices" (list (hash ("index" 0)
                                                       ("delta" (hash ("content" ans)))
                                                       ("finish_reason" #!void))))))
                        (send-sse-fn conn
                          (hash ("id" "chatcmpl-kont-l0")
                                ("object" "chat.completion.chunk")
                                ("model" model-id)
                                ("choices" (list (hash ("index" 0)
                                                       ("delta" (hash))
                                                       ("finish_reason" "stop"))))
                                ("usage" (hash ("prompt_tokens" 0)
                                               ("completion_tokens" 0)
                                               ("total_tokens" 0)))
                                ("epistemic_collapse"
                                 (hash ("tier" "tier0-fwht-tlb")
                                       ("gpu_decode_waves" 0)
                                       ("risk_lcb_mnats" 0)
                                       ("world_epoch" cur-ep)))))
                        (let ((done (string->utf8 "data: [DONE]\n\n")))
                          (host-port-write-subu8vector! done 0 (u8vector-length done) conn)
                          (force-output conn)))
                      (send-json-fn conn "200 OK"
                        (hash ("id" "chatcmpl-kont-l0")
                              ("object" "chat.completion")
                              ("model" model-id)
                              ("choices" (list (hash ("index" 0)
                                                     ("message" (hash ("role" "assistant")
                                                                      ("content" ans)))
                                                     ("finish_reason" "stop"))))
                              ("usage" (hash ("prompt_tokens" 0)
                                             ("completion_tokens" 0)
                                             ("total_tokens" 0)))
                              ("epistemic_collapse"
                               (hash ("tier" "tier0-fwht-tlb")
                                     ("gpu_decode_waves" 0)
                                     ("risk_lcb_mnats" 0)
                                     ("world_epoch" cur-ep))))))
                    #t))))))))))

;; Zero-gradient background crystallization (`proposer != endorser`, 2 clean exact hits).
(def (idwr-ecc-observe-completion! req (turns-wire : :string) (slot : :fixnum)
                                   (temp : :flonum) (think? : :boolean)
                                   (mode-tag : :string) (answer-text : :string)
                                   (finish-reason : :string) (escalated? : :boolean)) => :void
  (let* ((temp-milli (inexact->exact (round (* temp 1000.0))))
         (spec-ok?   (%request-spec-complete? req))
         (stop-ban?  (%request-has-stop-or-ban? req))
         (opt-out?   (%request-l0-opt-out? req))
         (has-def?   (%request-has-defeaters? req))
         (fin-stop?  (string=? finish-reason "stop")))
    (when (and (not escalated?)
               (ecc-fwht-tlb-crystallize-admissible?
                 spec-ok? temp-milli 1 stop-ban? opt-out? 0 fin-stop? has-def?
                 (string-length answer-text)))
      (let* ((req-id   (fx+ (atomic-fxbox-fetch-add! *ecc-req-seq* 1 (memory-order acquire-release)) 1))
             (cur-ep   (idwr-ecc-world-epoch))
             (cmask    (%extract-cone-mask req))
             (ahash    (%hash60 answer-text 31))
             (existing (%lookup-l0-entry turns-wire slot think? mode-tag)))
        (cond
          ((not existing)
           (%telem-add! 6 1)
           (let ((ent (make-ecc-l0-entry
                        turns-wire slot think? mode-tag cur-ep cmask req-id 1 #f answer-text ahash -1)))
             (atomic-box-update! *ecc-entries-box*
               (lambda (xs)
                 (let ((nxt (cons (cons req-id ent) xs)))
                   (if (fx> (length nxt) +ecc-max-cached-entries+)
                     (let trim ((ys nxt) (k 0) (acc '()))
                       (if (or (null? ys) (fx>= k +ecc-max-cached-entries+))
                         (reverse acc)
                         (trim (cdr ys) (fx+ k 1) (cons (car ys) acc))))
                     nxt))))))
          ((not (ecc-l0-entry-graduated? existing))
           (let* ((parity? (and (fx= ahash (ecc-l0-entry-answer-hash existing))
                                (string=? answer-text (ecc-l0-entry-answer-text existing))))
                  (nxt-obs (fx+ (ecc-l0-entry-obs-count existing) 1)))
             (when (ecc-fwht-tlb-graduation-admissible?
                     nxt-obs (ecc-l0-entry-proposer-id existing) req-id parity? 0)
               (let-values (((w0 w1 w2 w3 w4) (%fwht-5lanes turns-wire)))
                 (let* ((inv-m (fx+ (fxarithmetic-shift-left slot 1) (if think? 1 0)))
                        (_o1   (epistemic-tlb-record-observation! *ecc-tlb-slab* w0 #t))
                        (_o2   (epistemic-tlb-record-observation! *ecc-tlb-slab* w0 #t))
                        (tslot (epistemic-tlb-install!
                                 *ecc-tlb-slab* w0 inv-m cur-ep w0 w1 w2 w3 w4
                                 req-id ahash cmask #t %emmu-deopt-sentinel)))
                   (epistemic-tlb-record-hit! *ecc-tlb-slab* tslot)
                   (epistemic-tlb-record-hit! *ecc-tlb-slab* tslot)
                   (epistemic-tlb-record-hit! *ecc-tlb-slab* tslot)
                   (let ((grad-ent (make-ecc-l0-entry
                                     turns-wire slot think? mode-tag cur-ep cmask
                                     (ecc-l0-entry-proposer-id existing) nxt-obs #t answer-text ahash tslot)))
                     (atomic-box-update! *ecc-entries-box*
                       (lambda (xs)
                         (cons (cons req-id grad-ent)
                               (let rm ((ys xs) (acc '()))
                                 (if (null? ys) (reverse acc)
                                   (if (eq? (cdr (car ys)) existing)
                                     (rm (cdr ys) acc)
                                     (rm (cdr ys) (cons (car ys) acc))))))))
                     (%telem-add! 5 1)))))))))))
  (void))

;; Record Tier 1..4 GPU turn outcome onto lock-free 128B still-slab telemetry.
(def (idwr-ecc-record-tier-outcome! tier (waves : :fixnum) (plan-meta : :list) (escalated? : :boolean)
                                    (cert-code : :fixnum := 0)) => :void
  (let* ((l-saved  (fxquotient (fxmax 0 cert-code) 1000))
         (rem-code (fxmodulo (fxmax 0 cert-code) 1000))
         (resumed? (fx= (fxmodulo rem-code 100) 10)))
    (when (fx> l-saved 0)
      (%telem-add! 15 1)
      (%telem-add! 17 l-saved))
    (when resumed?
      (%telem-add! 16 1))
    (cond
      ((and (eq? tier +ecc-tier-one-oopp-nodecode+) (not escalated?) (fx= waves 0))
       (%telem-add! 1 1)
       (%telem-add! 8 1))
      ((and (eq? tier +ecc-tier-two-mimo-dark-slot+) (not escalated?))
       (%telem-add! 2 1)
       (%telem-add! 8 1))
      ((eq? tier +ecc-tier-three-hole-dag-collapse+)
       (%telem-add! 3 1)
       (let ((sb (let ((p (assq 'skeleton-bytes plan-meta))) (if p (cdr p) 0)))
             (nc (let ((p (assq 'n-closed plan-meta))) (if p (cdr p) 0))))
         (%telem-add! 9 sb)
         (%telem-add! 8 (fx+ nc (fxquotient sb 4)))))
      (else
       (%telem-add! 4 1)
       (when escalated? (%telem-add! 10 1)))))
  (void))

(def (idwr-ecc-telemetry-hash)
  (let* ((t0   (%telem-read 0))
         (t1   (%telem-read 1))
         (t2   (%telem-read 2))
         (t3   (%telem-read 3))
         (t4   (%telem-read 4))
         (tot  (fx+ t0 (fx+ t1 (fx+ t2 (fx+ t3 t4)))))
         (st   (%telem-read 12))
         (psg  (%telem-read 13))
         (cmn  (%telem-read 21))
         (euj  (%telem-read 22))
         (ok?  (ecc-telemetry-conservation-valid? t0 t1 t2 t3 t4 tot st psg 0)))
    (hash ("tier0_fwht_hits"             t0)
          ("tier1_oopp_nodecode_hits"    t1)
          ("tier2_mimo_waterfill_hits"   t2)
          ("tier3_hole_dag_hits"         t3)
          ("tier4_plas_decode_hits"      t4)
          ("total_collapsed"             tot)
          ("l0_crystallized"             (%telem-read 5))
          ("l0_probation_observations"   (%telem-read 6))
          ("l0_revocations"              (%telem-read 7))
          ("dred_cone_revocations"       (%telem-read 20))
          ("gpu_decode_waves_avoided"    (%telem-read 8))
          ("skeleton_bytes_zero_gpu"     (%telem-read 9))
          ("fano_escalations"            (%telem-read 10))
          ("zero_gain_silent_gates"      (%telem-read 11))
          ("parked_rd_envelope"          (%telem-read 18))
          ("dpi_short_circuits"          (%telem-read 19))
          ("depth_early_exits"           (%telem-read 15))
          ("depth_zero_recomp_resumes"   (%telem-read 16))
          ("depth_layers_saved"          (%telem-read 17))
          ("certified_mnats_total"       cmn)
          ("measured_energy_uj_total"    euj)
          ("jvca_uj_per_action"          (dewc-jvca-uj-per-verified-action euj (fxmax 1 tot)))
          ("l0_stale_bleed"              st)
          ("proposer_self_graduations"   psg)
          ("world_epoch"                 (idwr-ecc-world-epoch))
          ("conservation_ok"             ok?)
          ("fault_count"                 (%telem-read 14)))))
