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
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 make-still-telemetry-sink telemetry-sink-record-slot!
                 telemetry-sink-read-slot telemetry-sink-reset!)
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-nodecode-bridge
                 slot-collapse-encode-nodecode-strategy
                 slot-collapse-encode-holedag-strategy
                 slot-collapse-parse-hole-template)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!))

(export
  idwr-ecc-world-epoch
  idwr-ecc-revoke-world-epoch!
  idwr-ecc-revoke-cone!
  idwr-ecc-reset!
  idwr-ecc-extract-request-plan
  idwr-ecc-try-l0-short-circuit!
  idwr-ecc-observe-completion!
  idwr-ecc-record-tier-outcome!
  idwr-ecc-telemetry-hash
  idwr-ecc-fault-count
  reset-idwr-ecc-fault-count!)

;; Lock-free 128B `still`-slab telemetry (16 slots):
;;   0=tier0_fwht_hits    1=tier1_oopp_nodecode_hits  2=tier2_mimo_waterfill_hits
;;   3=tier3_hole_dag_hits 4=tier4_plas_decode_hits   5=l0_crystallized
;;   6=l0_probation_obs   7=l0_revocations            8=gpu_decode_waves_avoided
;;   9=skeleton_bytes_zero_gpu 10=fano_escalations    11=zero_gain_silent_gates
;;   12=l0_stale_bleed    13=proposer_self_grads      14=fault_count
(def %ecc-telem-sink
  (make-still-telemetry-sink
    16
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
      ecc-gateway-faults)))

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

(def (idwr-ecc-world-epoch) => :fixnum
  (atomic-fxbox-ref *ecc-world-epoch* (memory-order acquire)))

;; O(1) coupled world-epoch bump revoking all prior-epoch L0 entries (`0%` stale bleed).
(def (idwr-ecc-revoke-world-epoch!) => :fixnum
  (let ((nxt (fx+ (atomic-fxbox-fetch-add! *ecc-world-epoch* 1 (memory-order acquire-release)) 1)))
    (atomic-box-set! *ecc-entries-box* '() (memory-order release))
    (%telem-add! 7 1)
    nxt))

;; O(1) coupled DReD fact-cone revocation across both `EpistemicTlbSlab.` and entry cache.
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
              (if (fx= (fxand (ecc-l0-entry-cone-mask e) cone-mask) 0)
                (filt (cdr cur) (cons (car cur) acc))
                (filt (cdr cur) acc)))))))
    (%telem-add! 7 1))
  (void))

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
    (let* ((raw (hash-get req "epistemic_cone_mask"))
           (m0  (if (and (fixnum? raw) (fx>= raw 0)) (fxand raw #x000FFFFFFFFFFFFF) 0))
           (fids (hash-get req "fact_ids")))
      (if (not (list? fids))
        m0
        (let lp ((xs fids) (acc m0 :- :fixnum)) => :fixnum
          (if (null? xs)
            acc
            (let ((f (car xs)))
              (lp (cdr xs)
                  (if (and (string? f) (fx> (string-length f) 0))
                    (fxior acc (fxarithmetic-shift-left 1 (fxmodulo (%hash60 f 17) 52)))
                    acc)))))))))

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
       (let* ((tier (ecc-collapse-tier-select spec-ok? temp-milli #f #f #f (length opts-raw) #f has-def?))
              (eff  (if (eq? tier +ecc-tier-one-oopp-nodecode+)
                      (slot-collapse-encode-nodecode-strategy max-risk min-margin auto-esc? opts-raw)
                      base-strategy)))
         (values #t tier eff (string-append "nodecode:" (number->string (length opts-raw)) ":" (car opts-raw))
                 `((n-options . ,(length opts-raw)) (max-risk-mnats . ,max-risk) (auto-escalate . ,auto-esc?))
                 #f #f)))
      (else
       (values #t +ecc-tier-four-plas-wavefront+ base-strategy "base" '() #f #f)))))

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
(def (idwr-ecc-record-tier-outcome! tier (waves : :fixnum) (plan-meta : :list) (escalated? : :boolean)) => :void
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
     (when escalated? (%telem-add! 10 1))))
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
         (ok?  (ecc-telemetry-conservation-valid? t0 t1 t2 t3 t4 tot st psg 0)))
    (hash ("tier0_fwht_hits"            t0)
          ("tier1_oopp_nodecode_hits"   t1)
          ("tier2_mimo_waterfill_hits"  t2)
          ("tier3_hole_dag_hits"        t3)
          ("tier4_plas_decode_hits"     t4)
          ("total_collapsed"            tot)
          ("l0_crystallized"            (%telem-read 5))
          ("l0_probation_observations"  (%telem-read 6))
          ("l0_revocations"             (%telem-read 7))
          ("gpu_decode_waves_avoided"   (%telem-read 8))
          ("skeleton_bytes_zero_gpu"    (%telem-read 9))
          ("fano_escalations"           (%telem-read 10))
          ("zero_gain_silent_gates"     (%telem-read 11))
          ("l0_stale_bleed"             st)
          ("proposer_self_graduations"  psg)
          ("world_epoch"                (idwr-ecc-world-epoch))
          ("conservation_ok"            ok?)
          ("fault_count"                (%telem-read 14)))))
