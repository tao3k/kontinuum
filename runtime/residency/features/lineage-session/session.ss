;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/lineage-session/session
;;; Feature:   `(emmu-kv +lineage-session)` request-lineage session binding over
;;;            the single-authority `:tao3k/kontinuum/std/algorithms/lineage-pool`
;;;            ledger: scope-salted lineage keys, residency-gated trajectory and
;;;            stream publication, per-request speculative control, and decoded
;;;            speculative option projection.
;;;
;;; Strictly ZERO server imports, ZERO local mutable tables, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        "./types.ss"
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

(export opt-hash-table?
        (struct-out spec-phase-ctrl)
        get-or-init-spec-ctrl!
        take-spec-ctrl!
        structural-trigger-piece?
        hard-json-anchor-piece?
        cleanup-req-hist!
        get-req-history-s32!
        fnv64-chain
        parse-spec-options
        lineage-pool-session-ledger
        ensure-lineage-pool!
        clear-lineage-pool!
        lineage-pool-metrics
        mark-disable-lineage-draft!
        lineage-draft-disabled?
        cleanup-lineage-draft-flag!
        salt-lineage-key-with-producer
        req-lineage-key
        maybe-publish-stream-chunk!
        publish-req-trajectory!
        publish-recent-verified-slice!
        publish-prompt-gen-seam!
        lineage-pool-pressure-suppressions
        (interface-out LineageSessionIface)
        make-lineage-session-iface)

;; Request option lookup over a decoded option map (string keys).
(def (%lineage-opt-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

;; Single authoritative session ledger eagerly initialized at load time
;; (eliminating check-then-act init races and server-local hash tables).
(def *default-lineage-session*
  (lineage-session-create 32 4096 +lp-default-stream-stride+))
(def *lp-pressure-suppressions* (make-atomic-fxbox 0))

(def (lineage-pool-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *lp-pressure-suppressions* (memory-order acquire)))

(def (%lineage-publish-allowed?) => :boolean
  (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
    (if (mesh-residency-lineage-publish-admissible? adm? madm? plvl)
      #t
      (begin
        (atomic-fxbox-fetch-add! *lp-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-lineage-suppression!)
        #f))))

(def (lineage-pool-session-ledger)
  *default-lineage-session*)

(def (opt-hash-table? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

(def (ensure-lineage-pool!)
  (lineage-session-pool *default-lineage-session*))

(def (clear-lineage-pool!)
  => :void
  (lineage-session-clear-all! *default-lineage-session*))

(def (lineage-pool-metrics)
  (lineage-session-metrics *default-lineage-session*))

(def (get-or-init-spec-ctrl! (rid : :string) (init-w : :fixnum))
  => spec-phase-ctrl
  (lineage-session-get-or-init-spec-ctrl! *default-lineage-session* rid init-w))

(def (take-spec-ctrl! (rid : :string))
  => (Maybe spec-phase-ctrl)
  (lineage-session-take-spec-ctrl! *default-lineage-session* rid))

(def (cleanup-req-hist! (rid : :string))
  => :void
  (lineage-session-cleanup-hist! *default-lineage-session* rid))

(def (get-req-history-s32! (req : gen-req))
  (using (r req :- gen-req)
    (lineage-session-sync-history-s32!
      *default-lineage-session*
      r.id r.pvec r.gen-ids r.max-tokens (if r.contract #t #f))))

(def (mark-disable-lineage-draft! (rid : :string))
  => :void
  (lineage-session-mark-disable-draft! *default-lineage-session* rid))

(def (lineage-draft-disabled? (rid : :string))
  => :boolean
  (lineage-session-draft-disabled? *default-lineage-session* rid))

(def (cleanup-lineage-draft-flag! (rid : :string))
  => :void
  (lineage-session-cleanup-draft-flag! *default-lineage-session* rid))

(def (req-lineage-key (req : gen-req))
  => :integer
  (using (r req :- gen-req)
    (cond
     ((or r.disable-sharing? (lineage-draft-disabled? r.id)) 0)
     ((> r.spine-hash 0)
      (salt-lineage-key-with-producer
        r.spine-hash
        (kv-scope-composite-scope-key r.gov)))
     ((> r.phash 0)
      (salt-lineage-key-with-producer
        r.phash
        (kv-scope-composite-scope-key r.gov)))
     (else 0))))

(def (maybe-publish-stream-chunk! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (%lineage-publish-allowed?))
        (lineage-session-publish-stream-chunk!
          *default-lineage-session* r.id lkey r.decode-step r.gen-ids)))
    (void)))

(def (publish-req-trajectory! (req : gen-req) (ordered-ids : :list) (reason : :symbol))
  => :void
  (using (r req :- gen-req)
    (let* ((lkey (req-lineage-key req))
           (aborted? (if (memq reason '(cancelled timeout oom)) #t #f))
           (allow? (and (not r.contract) (not aborted?) (%lineage-publish-allowed?))))
      (lineage-session-publish-trajectory!
        *default-lineage-session* r.id lkey r.pvec r.plen ordered-ids allow? aborted?))
    (void)))

(def (publish-recent-verified-slice! (req : gen-req) (max-k : :fixnum))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (fx> max-k 1)
                 (%lineage-publish-allowed?))
        (lineage-session-publish-recent-slice!
          *default-lineage-session* lkey r.gen-ids max-k)))
    (void)))

(def (publish-prompt-gen-seam! (req : gen-req) (max-gen : :fixnum := 8))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (fx> r.plen 0) (fx> max-gen 0)
                 (%lineage-publish-allowed?))
        (lineage-session-publish-prompt-gen-seam!
          *default-lineage-session* lkey r.pvec r.plen r.gen-ids max-gen)))
    (void)))

(def *default-spec-mode* (make-parameter "off"))

;; Extracts speculative request options:
;;   (values spec-w spec-branches adaptive-cutoff verify-logits? disable-sharing?)
;; `spec-w`: 0..63 fixed window, -1 => "auto", -2 => "ridge_cap".
;; Antitonely contracts `(spec-w, spec-b)` under live residency pressure.
(def (parse-spec-options (obj :~ hash-table?) (req-id :? :string))
  (when (and req-id (eq? (%lineage-opt-get obj "disable_lineage_draft") #t))
    (mark-disable-lineage-draft! req-id))
  (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
    (let* ((em-raw (%lineage-opt-get obj "execution_mode"))
           (sw-raw (or (%lineage-opt-get obj "speculative_w") (%lineage-opt-get obj "speculative_k")))
           (def-em (let ((m (*default-spec-mode*))) (if (string? m) m "off")))
           (raw-w (cond
                   ((and (string? em-raw) (string=? em-raw "auto")) -1)
                   ((and (string? em-raw) (string=? em-raw "ridge_cap")) -2)
                   ((and (string? em-raw) (string=? em-raw "off")) 0)
                   ((and (string? sw-raw) (string=? sw-raw "auto")) -1)
                   ((and (real? sw-raw) (>= sw-raw 0)) (fxmin +spec-alloc-max-w+ (inexact->exact (floor sw-raw))))
                   ((string=? def-em "auto") -1)
                   ((string=? def-em "ridge_cap") -2)
                   (else 0)))
           (spec-w (mesh-residency-effective-lineage-spec-w raw-w adm? madm? plvl))
           (sb-raw (%lineage-opt-get obj "speculative_branches"))
           (raw-b (if (and (real? sb-raw) (> sb-raw 1)) (fxmin 4 (inexact->exact (floor sb-raw))) 1))
           (spec-b (mesh-residency-effective-lineage-spec-branches raw-b adm? madm? plvl))
           (ac-raw (%lineage-opt-get obj "adaptive_cutoff_milli"))
           (ad-flag (eq? (%lineage-opt-get obj "adaptive_spec") #t))
           (adaptive-cut (cond
                          ((and (real? ac-raw) (> ac-raw 0)) (inexact->exact (floor ac-raw)))
                          (ad-flag 1350)
                          (else 0)))
           (verify-logits? (eq? (%lineage-opt-get obj "verify_logits_hash") #t))
           (disable-sharing? (eq? (%lineage-opt-get obj "disable_sharing") #t)))
      (values spec-w spec-b adaptive-cut verify-logits? disable-sharing?))))

(defstruct %lineage-session-adapter () final: #t)

(defmethod {session-ledger %lineage-session-adapter}
  (lambda (_self) (lineage-pool-session-ledger)))
(defmethod {metrics %lineage-session-adapter}
  (lambda (_self) (lineage-pool-metrics)))
(defmethod {spec-options %lineage-session-adapter}
  (lambda (_self obj req-id) (parse-spec-options obj req-id)))
(defmethod {lineage-key %lineage-session-adapter}
  (lambda (_self req) (req-lineage-key req)))
(defmethod {publish-trajectory! %lineage-session-adapter}
  (lambda (_self req ordered-ids reason) (publish-req-trajectory! req ordered-ids reason)))
(defmethod {pressure-suppressions %lineage-session-adapter}
  (lambda (_self) (lineage-pool-pressure-suppressions)))

(def (make-lineage-session-iface)
  (LineageSessionIface (make-%lineage-session-adapter)))
