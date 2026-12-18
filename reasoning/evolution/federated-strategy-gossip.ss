;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Federated Strategy Gossip &
;;; Shadow-Evaluation Admission (`reasoning/evolution/federated-strategy-gossip.ss`).
;;;
;;; Synchronized with `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO transport coupling):
;;;   - Canonical FNV-64 sealing & verification for arbitrary N-lane remote peer
;;;     strategy proposals (`FederatedEvolutionShadowSafety.lean` Theorems 1–3).
;;;   - Fail-closed inbox enforcing digest integrity, non-future freshness
;;;     (`0 <= now - epoch <= max-stale`), local heterogeneous-host `min-reserve`
;;;     & `min-cooldown`, N-lane sum `<= 100`, `0-ULP` custody, and Byzantine
;;;     quarantine / anti-oscillation taboo.
;;;   - Plugs cleanly into ANY `self-evolution-controller` as an open
;;;     `EvolutionMutatorProto.` (`make-federated-shadow-mutator`) and into ANY
;;;     `CadenceOrchestratorProto.` as an open `CadenceStageProto.`
;;;     (`make-federated-gossip-stage`) with ZERO edits to core engines!

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o .@ .call .mix .has? force-object)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ fnv64-mix-u8 fnv64-u8vector)
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        (only-in :tao3k/kontinuum/std/protocols/objects CadenceStageProto.))

(export (struct-out federated-strategy-proposal)
        compute-proposal-fnv64
        seal-federated-strategy-proposal
        verify-federated-strategy-proposal?
        federated-proposal-fresh?
        proposal->wire-hash
        wire-hash->proposal
        federated-strategy-inbox
        federated-strategy-inbox?
        new-federated-strategy-inbox
        inbox-ingest-proposal!
        inbox-quarantine-strategy!
        inbox-drain-admissible!
        pool-admissible-proposals
        inbox-stats
        make-federated-shadow-mutator
        make-federated-gossip-stage
        FederatedStrategyGossipContract.
        federated-strategy-gossip-sealed?)

(def (%fnv64-byte (h : :integer) (b : :fixnum)) => :integer
  (:- (fnv64-mix-u8 h b) :integer))

(def (%fnv64-str (h : :integer) (s : :string)) => :integer
  (:- (fnv64-u8vector (string->bytes s) (fnv64-mix-u8 h #x1f)) :integer))

(def (%fnv64-int (h : :integer) (v : :integer)) => :integer
  (%fnv64-str h (number->string v)))

(defstruct federated-strategy-proposal
  ((origin-node-id         : :string)
   (epoch                  : :integer)
   (strategy-name          : :symbol)
   (lane-weights           : :list)
   (cooldown-epochs        : :fixnum)
   (host-reserve-bytes     : :integer)
   (observed-tok-s         : :integer)
   (ulp0-clean?            : :boolean)
   (payload-fnv64          : :integer)
   (empirical-utility-x100 : :integer)
   (evidence-count         : :integer)
   (regime-signature       : :string)
   (corroborating-peers    : :integer)
   (predicted-next-regime  : :string))
  constructor: :init!
  final: #t
  id: tao3k/kontinuum#federated-strategy-proposal)

(defmethod {:init! federated-strategy-proposal}
  (lambda (self origin epoch strat-name lw cd res obs ulp dig
                (emp-u 100) (ev-n 0) (reg-sig "") (peers 1) (next-reg ""))
    (struct-instance-init! self origin epoch strat-name lw cd res obs ulp dig
                           (max 50 (min 200 (if (integer? emp-u) emp-u 100)))
                           (max 0 (if (integer? ev-n) ev-n 0))
                           (if (string? reg-sig) reg-sig "")
                           (if (and (integer? peers) (> peers 0)) peers 1)
                           (if (string? next-reg) next-reg ""))))

;; O(N log N) canonical lane sort with zero-alloc 0/1-elem fast path and
;; single symbol->string key extraction per lane (replaces O(N^2) append-reverse sort).
(def (%sort-lane-alist (lw : :list)) => :list
  (if (or (null? lw) (null? (cdr lw)))
    lw
    (map cdr
         (list-sort (lambda (a b) (string<=? (car a) (car b)))
                    (map (lambda (e) (cons (symbol->string (car e)) e)) lw)))))

(def (federated-proposal-fresh? (now-epoch : :integer)
                                (proposal-epoch : :integer)
                                (max-stale : :integer))
  => :boolean
  (and (>= max-stale 0)
       (>= now-epoch proposal-epoch)
       (<= (- now-epoch proposal-epoch) max-stale)))

(def (compute-proposal-fnv64 (origin : :string)
                             (epoch : :integer)
                             (strat-name : :symbol)
                             (lane-weights : :list)
                             (cooldown : :fixnum)
                             (reserve : :integer)
                             (obs-tok-s : :integer)
                             (ulp0? : :boolean)
                             (empirical-u-x100 : :integer := 100)
                             (evidence-count : :integer := 0)
                             (regime-sig : :string := "")
                             (predicted-next-reg : :string := ""))
  => :integer
  (let* ((h0 (%fnv64-str +fnv64-offset+ origin))
         (h1 (%fnv64-int h0 epoch))
         (h2 (%fnv64-str h1 (symbol->string strat-name)))
         (h3 (%fnv64-int h2 cooldown))
         (h4 (%fnv64-int h3 reserve))
         (h5 (%fnv64-int h4 obs-tok-s))
         (h6 (%fnv64-int h5 (if ulp0? 1 0)))
         (sl (%sort-lane-alist lane-weights))
         (hl (:- (let lp ((xs sl) (acc h6))
                   (if (null? xs)
                     acc
                     (let ((e (car xs)))
                       (lp (cdr xs)
                           (%fnv64-int (%fnv64-str acc (symbol->string (car e)))
                                       (:- (cdr e) :integer))))))
                 :integer))
         (hu (if (and (= empirical-u-x100 100) (= evidence-count 0))
               hl
               (%fnv64-int (%fnv64-int hl empirical-u-x100) evidence-count)))
         (hr (if (string=? regime-sig "")
               hu
               (%fnv64-str (%fnv64-str hu "reg=") regime-sig))))
    (if (string=? predicted-next-reg "")
      hr
      (%fnv64-str (%fnv64-str hr "next=") predicted-next-reg))))

(def (seal-federated-strategy-proposal (origin : :string)
                                       (epoch : :integer)
                                       strat
                                       (obs-tok-s : :integer)
                                       (empirical-u-x100 : :integer := 100)
                                       (evidence-count : :integer := 0)
                                       (regime-sig : :string := "")
                                       (predicted-next-reg : :string := ""))
  => federated-strategy-proposal
  (let* ((nm   (:- (.@ strat name) :symbol))
         (lw   (strategy-lane-weights strat))
         (cd   (:- (.@ strat cooldown-epochs) :fixnum))
         (res  (:- (.@ strat host-reserve-bytes) :integer))
         (ulp? (:- (.@ strat ulp0-clean?) :boolean))
         (eu   (max 50 (min 200 empirical-u-x100)))
         (en   (max 0 evidence-count))
         (rs   (if (string? regime-sig) regime-sig ""))
         (nr   (if (string? predicted-next-reg) predicted-next-reg ""))
         (dig  (compute-proposal-fnv64 origin epoch nm lw cd res obs-tok-s ulp? eu en rs nr)))
    (make-federated-strategy-proposal origin epoch nm lw cd res obs-tok-s ulp? dig eu en rs 1 nr)))

(def (verify-federated-strategy-proposal? (p : federated-strategy-proposal)) => :boolean
  (let ((lw (federated-strategy-proposal-lane-weights p)))
    (if (not (lane-weights-valid? lw))
      #f
      (= (federated-strategy-proposal-payload-fnv64 p)
         (compute-proposal-fnv64
           (federated-strategy-proposal-origin-node-id p)
           (federated-strategy-proposal-epoch p)
           (federated-strategy-proposal-strategy-name p)
           lw
           (federated-strategy-proposal-cooldown-epochs p)
           (federated-strategy-proposal-host-reserve-bytes p)
           (federated-strategy-proposal-observed-tok-s p)
           (federated-strategy-proposal-ulp0-clean? p)
           (federated-strategy-proposal-empirical-utility-x100 p)
           (federated-strategy-proposal-evidence-count p)
           (federated-strategy-proposal-regime-signature p)
           (federated-strategy-proposal-predicted-next-regime p))))))

(def (proposal->wire-hash (p : federated-strategy-proposal))
  (let ((lwh (make-hash-table)))
    (for-each (lambda (e) (hash-put! lwh (symbol->string (car e)) (cdr e)))
              (federated-strategy-proposal-lane-weights p))
    (hash ("origin_node_id"         (federated-strategy-proposal-origin-node-id p))
          ("epoch"                  (federated-strategy-proposal-epoch p))
          ("strategy_name"          (symbol->string (federated-strategy-proposal-strategy-name p)))
          ("lane_weights"           lwh)
          ("cooldown_epochs"        (federated-strategy-proposal-cooldown-epochs p))
          ("host_reserve_bytes"     (federated-strategy-proposal-host-reserve-bytes p))
          ("observed_tok_s"         (federated-strategy-proposal-observed-tok-s p))
          ("ulp0_clean"             (federated-strategy-proposal-ulp0-clean? p))
          ("payload_fnv64"          (federated-strategy-proposal-payload-fnv64 p))
          ("empirical_utility_x100" (federated-strategy-proposal-empirical-utility-x100 p))
          ("evidence_count"         (federated-strategy-proposal-evidence-count p))
          ("regime_signature"       (federated-strategy-proposal-regime-signature p))
          ("predicted_next_regime"  (federated-strategy-proposal-predicted-next-regime p)))))

(def (wire-hash->proposal h)
  (if (not (hash-table? h))
    #f
    (let* ((orig (hash-get h "origin_node_id"))
           (ep   (hash-get h "epoch"))
           (nms  (hash-get h "strategy_name"))
           (lwh  (hash-get h "lane_weights"))
           (cd   (hash-get h "cooldown_epochs"))
           (res  (hash-get h "host_reserve_bytes"))
           (tok  (hash-get h "observed_tok_s"))
           (ulp  (hash-get h "ulp0_clean"))
           (dig  (hash-get h "payload_fnv64"))
           (eu   (let ((v (hash-get h "empirical_utility_x100")))
                   (if (integer? v) (max 50 (min 200 v)) 100)))
           (en   (let ((v (hash-get h "evidence_count")))
                   (if (and (integer? v) (>= v 0)) v 0)))
           (rs   (let ((v (hash-get h "regime_signature")))
                   (if (string? v) v "")))
           (nr   (let ((v (hash-get h "predicted_next_regime")))
                   (if (string? v) v ""))))
      (if (not (and (string? orig) (> (string-length orig) 0)
                    (integer? ep)
                    (string? nms) (> (string-length nms) 0)
                    (hash-table? lwh)
                    (fixnum? cd) (fx> cd 0)
                    (integer? res) (>= res 0)
                    (integer? tok) (> tok 0)
                    (boolean? ulp) (integer? dig)))
        #f
        (let ((lw '()) (ok? #t))
          (for-each
            (lambda (k)
              (let ((v (hash-get lwh k)))
                (if (and (string? k) (integer? v))
                  (set! lw (cons (cons (string->symbol k) v) lw))
                  (set! ok? #f))))
            (hash-keys lwh))
          (and ok? (lane-weights-valid? lw)
               (make-federated-strategy-proposal
                 orig ep (string->symbol nms) (%sort-lane-alist lw) cd res tok ulp dig eu en rs 1 nr)))))))

;;; =========================================================================
;;; Fail-Closed Federated Strategy Inbox (Lean 4 Theorems 1 & 3)
;;; =========================================================================

(defstruct federated-strategy-inbox
  ((mu               : :object)
   (local-node-id    : :string)
   (max-stale        : :integer)
   (pending-b        : :t)
   (pending-len-b    : :t)
   (quarantine-tbl   : :t)
   (ingested-b       : :t)
   (rejected-bad-b   : :t)
   (rejected-stale-b : :t)
   (admitted-b       : :t))
  final: #t)

(def (new-federated-strategy-inbox (local-node-id : :string) (max-stale-epochs : :integer := 5))
  => federated-strategy-inbox
  (make-federated-strategy-inbox
    (make-completion-fifo-gate 'kont-fed-strat-inbox)
    local-node-id
    (if (> max-stale-epochs 0) max-stale-epochs 0)
    (make-atomic-box '())
    (make-atomic-fxbox 0)
    (make-hash-table-eq)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def +max-inbox-pending+ 1024)
(def +max-neg-evidence-queue+ 512)

(def (%lower-median-int (xs : :list)) => :integer
  (let* ((sorted (list-sort < xs))
         (n      (length sorted)))
    (:- (list-ref sorted (quotient (- n 1) 2)) :integer)))

(def (inbox-quarantine-strategy! (box-in : federated-strategy-inbox) (strat-name : :symbol)) => :void
  (with-completion-fifo-gate (federated-strategy-inbox-mu box-in)
    (hash-put! (federated-strategy-inbox-quarantine-tbl box-in) strat-name #t))
  (void))

;; Ingest a remote peer strategy proposal (from mTLS actor or test wire).
;; Immediately rejects tampered FNV-64 digests, self-echoes, quarantined names, and inbox overflow.
(def (inbox-ingest-proposal! (inb : federated-strategy-inbox)
                             (prop : federated-strategy-proposal))
  => :boolean
  (let ((nm (federated-strategy-proposal-strategy-name prop)))
    (cond
     ((string=? (federated-strategy-proposal-origin-node-id prop)
                (federated-strategy-inbox-local-node-id inb))
      #f)
     ((not (verify-federated-strategy-proposal? prop))
      (atomic-fxbox-fetch-add! (federated-strategy-inbox-rejected-bad-b inb) 1 (memory-order relaxed))
      (inbox-quarantine-strategy! inb nm)
      #f)
     (else
      (let ((status
             (:- (with-completion-fifo-gate (federated-strategy-inbox-mu inb)
                   (let ((pend (atomic-box-ref (federated-strategy-inbox-pending-b inb) (memory-order acquire)))
                         (plen (atomic-fxbox-ref (federated-strategy-inbox-pending-len-b inb) (memory-order acquire))))
                     (cond
                      ((hash-key? (federated-strategy-inbox-quarantine-tbl inb) nm) 'quarantined)
                      ((fx>= plen +max-inbox-pending+) 'overflow)
                      (else
                       (atomic-box-set! (federated-strategy-inbox-pending-b inb) (cons prop pend) (memory-order release))
                       (atomic-fxbox-set! (federated-strategy-inbox-pending-len-b inb) (fx+ plen 1) (memory-order release))
                       'ok))))
                 :symbol)))
        (if (eq? status 'ok)
          (begin
            (atomic-fxbox-fetch-add! (federated-strategy-inbox-ingested-b inb) 1 (memory-order relaxed))
            #t)
          (begin
            (atomic-fxbox-fetch-add! (federated-strategy-inbox-rejected-bad-b inb) 1 (memory-order relaxed))
            #f)))))))

;; Drain all pending proposals admissible on THIS host (`now-epoch`, `min-reserve`, `min-cooldown`).
(def (inbox-drain-admissible! (inb : federated-strategy-inbox)
                              (now-epoch : :integer)
                              (min-reserve : :integer)
                              (min-cooldown : :fixnum))
  => :list
  (:- (with-completion-fifo-gate (federated-strategy-inbox-mu inb)
        (let* ((raw   (reverse (atomic-box-ref (federated-strategy-inbox-pending-b inb) (memory-order acquire))))
               (q-tbl (federated-strategy-inbox-quarantine-tbl inb))
               (max-s (federated-strategy-inbox-max-stale inb))
               (ok    '()))
          (atomic-box-set! (federated-strategy-inbox-pending-b inb) '() (memory-order release))
          (atomic-fxbox-set! (federated-strategy-inbox-pending-len-b inb) 0 (memory-order release))
          (for-each
            (lambda (p)
              (let* ((ep  (federated-strategy-proposal-epoch p))
                     (nm  (federated-strategy-proposal-strategy-name p))
                     (cd  (federated-strategy-proposal-cooldown-epochs p))
                     (res (federated-strategy-proposal-host-reserve-bytes p))
                     (ulp (federated-strategy-proposal-ulp0-clean? p))
                     (lw  (federated-strategy-proposal-lane-weights p)))
                (cond
                 ((not (federated-proposal-fresh? now-epoch ep max-s))
                  (atomic-fxbox-fetch-add! (federated-strategy-inbox-rejected-stale-b inb) 1 (memory-order relaxed)))
                 ((or (not ulp)
                      (hash-key? q-tbl nm)
                      (< cd min-cooldown)
                      (< res min-reserve)
                      (not (lane-weights-valid? lw))
                      (not (verify-federated-strategy-proposal? p)))
                  (hash-put! q-tbl nm #t)
                  (atomic-fxbox-fetch-add! (federated-strategy-inbox-rejected-bad-b inb) 1 (memory-order relaxed)))
                 (else
                  (atomic-fxbox-fetch-add! (federated-strategy-inbox-admitted-b inb) 1 (memory-order relaxed))
                  (set! ok (cons p ok))))))
            raw)
          (reverse ok)))
      :list))

;; Deduplicate admissible proposals by `(strategy-name, canonical-lane-weights-key, origin-node-id)`
;; (1 vote per peer per distinct content vector, keeping latest epoch) and pool multi-peer evidence
;; with per-peer Sybil cap, LCB dispersion penalty & conservative `max(cooldown)` / `max(reserve)`
;; safety envelopes (`FederatedConsensusAndAdaptiveCadence.lean` Thms 1-2, 5, 7).
(def (pool-admissible-proposals (props : :list)
                                (max-peer-evidence : :integer := 16)
                                (beta-x100 : :integer := 50))
  => :list
  (let ((by-key (make-hash-table))
        (order  '()))
    (for-each
      (lambda (p)
        (let* ((nm   (federated-strategy-proposal-strategy-name p))
               (rs   (federated-strategy-proposal-regime-signature p))
               (ckey (string-append (symbol->string nm) "|"
                                    (canonical-lane-weights-key
                                      (federated-strategy-proposal-lane-weights p))
                                    "|" rs))
               (org  (federated-strategy-proposal-origin-node-id p))
               (tbl  (or (hash-get by-key ckey)
                         (let ((t (make-hash-table)))
                           (hash-put! by-key ckey t)
                           (set! order (cons ckey order))
                           t)))
               (prev (hash-get tbl org)))
          (when (or (not prev)
                    (>= (federated-strategy-proposal-epoch p)
                        (federated-strategy-proposal-epoch prev)))
            (hash-put! tbl org p))))
      props)
    (let ((out '()))
      (for-each
        (lambda (ckey)
          (let* ((tbl   (hash-get by-key ckey))
                 (plist (map (lambda (k) (hash-get tbl k)) (hash-keys tbl)))
                 (nm    (federated-strategy-proposal-strategy-name (car plist))))
            (if (null? (cdr plist))
              (let* ((p  (car plist))
                     (en (federated-strategy-proposal-evidence-count p))
                     (cn (if (<= en 0) 0 (min en (if (> max-peer-evidence 0) max-peer-evidence 1)))))
                (if (= cn en)
                  (set! out (cons p out))
                  (let* ((orig (federated-strategy-proposal-origin-node-id p))
                         (ep   (federated-strategy-proposal-epoch p))
                         (lw   (federated-strategy-proposal-lane-weights p))
                         (cd   (federated-strategy-proposal-cooldown-epochs p))
                         (res  (federated-strategy-proposal-host-reserve-bytes p))
                         (tok  (federated-strategy-proposal-observed-tok-s p))
                         (ulp  (federated-strategy-proposal-ulp0-clean? p))
                         (eu   (federated-strategy-proposal-empirical-utility-x100 p))
                         (rs   (federated-strategy-proposal-regime-signature p))
                         (nr   (federated-strategy-proposal-predicted-next-regime p))
                         (dig  (compute-proposal-fnv64 orig ep nm lw cd res tok ulp eu cn rs nr)))
                    (set! out
                      (cons (make-federated-strategy-proposal
                              orig ep nm lw cd res tok ulp dig eu cn rs 1 nr)
                            out)))))
              ;; Multi-peer content-addressed consensus pool: Sybil cap + LCB dispersion penalty +
              ;; Byzantine-robust lower-median `observed_tok_s` + canonical FNV-64 re-seal!
              (let* ((pairs  (map (lambda (p)
                                    (cons (federated-strategy-proposal-empirical-utility-x100 p)
                                          (federated-strategy-proposal-evidence-count p)))
                                  plist))
                     (rep    (let lp ((xs (cdr plist)) (best (car plist)))
                               (if (null? xs)
                                 best
                                 (let ((nx (car xs)))
                                   (if (> (federated-strategy-proposal-epoch nx)
                                          (federated-strategy-proposal-epoch best))
                                     (lp (cdr xs) nx)
                                     (lp (cdr xs) best))))))
                     (max-cd (apply max (map federated-strategy-proposal-cooldown-epochs plist)))
                     (max-r  (apply max (map federated-strategy-proposal-host-reserve-bytes plist)))
                     (med-t  (%lower-median-int (map federated-strategy-proposal-observed-tok-s plist)))
                     (cons-nr (let ((votes (make-hash-table)) (best-nr "") (best-vc 0))
                                (for-each
                                  (lambda (p)
                                    (let ((nr (federated-strategy-proposal-predicted-next-regime p)))
                                      (when (> (string-length nr) 0)
                                        (let ((c (+ 1 (or (hash-get votes nr) 0))))
                                          (hash-put! votes nr c)
                                          (when (or (> c best-vc)
                                                    (and (= c best-vc)
                                                         (> (string-length best-nr) 0)
                                                         (string<? nr best-nr)))
                                            (set! best-vc c)
                                            (set! best-nr nr))))))
                                  plist)
                                best-nr)))
                (let-values (((lcb-u pool-n _mad)
                              (pool-peer-evidence-lcb-x100 pairs max-peer-evidence beta-x100)))
                  (let* ((orig (federated-strategy-proposal-origin-node-id rep))
                         (ep   (federated-strategy-proposal-epoch rep))
                         (lw   (federated-strategy-proposal-lane-weights rep))
                         (rs   (federated-strategy-proposal-regime-signature rep))
                         (dig  (compute-proposal-fnv64
                                 orig ep nm lw (:- max-cd :fixnum) (:- max-r :integer)
                                 (:- med-t :integer) #t (:- lcb-u :integer) (:- pool-n :integer)
                                 rs cons-nr)))
                    (set! out
                      (cons (make-federated-strategy-proposal
                              orig ep nm lw (:- max-cd :fixnum) (:- max-r :integer)
                              (:- med-t :integer) #t dig (:- lcb-u :integer) (:- pool-n :integer)
                              rs (length plist) cons-nr)
                            out))))))))
        (reverse order))
      (reverse out))))

(def (inbox-stats (inb : federated-strategy-inbox))
  (let-values (((pend qcnt)
                (with-completion-fifo-gate (federated-strategy-inbox-mu inb)
                  (values (atomic-fxbox-ref (federated-strategy-inbox-pending-len-b inb) (memory-order acquire))
                          (hash-length (federated-strategy-inbox-quarantine-tbl inb))))))
    (hash ("local_node_id"    (federated-strategy-inbox-local-node-id inb))
          ("pending_count"    pend)
          ("quarantine_count" qcnt)
          ("ingested"         (atomic-fxbox-ref (federated-strategy-inbox-ingested-b inb) (memory-order acquire)))
          ("admitted"         (atomic-fxbox-ref (federated-strategy-inbox-admitted-b inb) (memory-order acquire)))
          ("rejected_bad"     (atomic-fxbox-ref (federated-strategy-inbox-rejected-bad-b inb) (memory-order acquire)))
          ("rejected_stale"   (atomic-fxbox-ref (federated-strategy-inbox-rejected-stale-b inb) (memory-order acquire))))))

;;; =========================================================================
;;; Open Pluggable `EvolutionMutatorProto.` & `CadenceStageProto.` Factories
;;; =========================================================================

;; Plug into ANY `self-evolution-controller` via `self-evolution-register-mutator!`:
;; Drains locally-admissible remote peer proposals and offers them into the local
;; Pareto frontier + local regression watchdog (Lean 4 Theorems 1–3)!
(def (make-federated-shadow-mutator (inb : federated-strategy-inbox)
                                    (epoch-fn (lambda () 0))
                                    (mut-name : :symbol := 'federated-shadow-eval)
                                    (prior-weight : :integer := 4)
                                    (max-peer-evidence : :integer := 16)
                                    (lcb-beta-x100 : :integer := 50)
                                    (regime-mem #f)
                                    (min-neg-quorum : :integer := 2))
  (.mix (.o name: mut-name
            inbox: inb
            .propose:
              (lambda (_inc win min-res min-cd extra add!)
                (let* ((now-ep (:- (epoch-fn) :integer))
                       (ha     (overclock-telemetry-window-host-avail-bytes win))
                       (ltok   (max 1 (overclock-telemetry-window-tok-s win)))
                       (raw    (inbox-drain-admissible! inb now-ep min-res min-cd))
                       (props  (pool-admissible-proposals raw max-peer-evidence lcb-beta-x100))
                       (cur-r  (and regime-mem (.call regime-mem .classify extra)))
                       ;; O(R) pre-index of raw peer transition votes, avoiding O(P * R) inner scans.
                       (raw-votes
                        (and regime-mem
                             (let ((idx (make-hash-table)))
                               (for-each
                                 (lambda (rp)
                                   (let ((rnr (federated-strategy-proposal-predicted-next-regime rp))
                                         (rrs (federated-strategy-proposal-regime-signature rp)))
                                     (when (and (fx> (string-length rrs) 0) (fx> (string-length rnr) 0))
                                       (let* ((k (string-append
                                                   (symbol->string (federated-strategy-proposal-strategy-name rp))
                                                   "|" rrs "|" rnr "|"
                                                   (canonical-lane-weights-key
                                                     (federated-strategy-proposal-lane-weights rp))))
                                              (oid (federated-strategy-proposal-origin-node-id rp))
                                              (cur (or (hash-get idx k) '())))
                                         (unless (member oid cur)
                                           (hash-put! idx k (cons oid cur)))))))
                                 raw)
                               idx))))
                  (for-each
                    (lambda (p)
                      (let* ((nm    (federated-strategy-proposal-strategy-name p))
                             (lw    (federated-strategy-proposal-lane-weights p))
                             (cd    (federated-strategy-proposal-cooldown-epochs p))
                             (res   (federated-strategy-proposal-host-reserve-bytes p))
                             (eu    (federated-strategy-proposal-empirical-utility-x100 p))
                             (en    (federated-strategy-proposal-evidence-count p))
                             (rs    (federated-strategy-proposal-regime-signature p))
                             (nr    (federated-strategy-proposal-predicted-next-regime p))
                             (peers (federated-strategy-proposal-corroborating-peers p))
                             (ptok  (project-federated-tok-s
                                      ltok (federated-strategy-proposal-observed-tok-s p) eu en prior-weight)))
                        (if (and regime-mem (> (string-length rs) 0))
                          (begin
                            ;; Pre-warm on strictly positive shrunk utility (`su > 100`, Thm 17) +
                            ;; bounded federated Markov transition edge seeding (`Aging/AntiFlap Thm 11`),
                            ;; OR Byzantine-safe quorum immune suppression (`su < 100` & `peers >= quorum`, Thms 19-20)!
                            (when (> en 0)
                              (let ((su (shrink-federated-utility-x100 eu en prior-weight))
                                    (st (.mix (.o name: nm
                                                  lane-weights: lw
                                                  cooldown-epochs: cd
                                                  host-reserve-bytes: res
                                                  predicted-tok-s: ptok
                                                  predicted-host-avail-bytes: ha
                                                  ulp0-clean?: #t)
                                              OverclockStrategyCandidate.)))
                                (cond
                                 ((> su 100)
                                  (.call regime-mem .seed-federated-champion!
                                         rs st su min-res min-cd (min max-peer-evidence en))
                                  (when (and (> (string-length nr) 0) (not (string=? rs nr)))
                                    ;; Attribute each distinct corroborating peer's transition vote in O(1) lookup.
                                    (let* ((vk   (string-append (symbol->string nm) "|" rs "|" nr "|"
                                                                (canonical-lane-weights-key lw)))
                                           (oids (and raw-votes (hash-get raw-votes vk))))
                                      (if (pair? oids)
                                        (for-each
                                          (lambda (oid)
                                            (.call regime-mem .seed-federated-transition! rs nr 1 oid))
                                          (reverse oids))
                                        (.call regime-mem .seed-federated-transition!
                                               rs nr 1 (federated-strategy-proposal-origin-node-id p))))))
                                 ((and (< su 100) (>= peers min-neg-quorum))
                                  (.call regime-mem .suppress-federated-champion! rs st su peers min-neg-quorum)))))
                            ;; Only shadow-evaluate immediately if peer's regime matches current local regime;
                            ;; unrelated regimes stay cleanly pre-warmed without polluting active workload!
                            (when (and (string? cur-r) (string=? rs cur-r))
                              (add! nm lw cd res ptok ha)))
                          (add! nm lw cd res ptok ha))))
                    props))))
        EvolutionMutatorProto.))

;; Plug into ANY `CadenceOrchestratorProto.` via `.register-stage!`:
;; Publishes newly confirmed local strategies, drains rollback negative-evidence immune alerts,
;; and runs bounded round-robin Anti-Entropy Regime Catalog Sync (`Lean 4 Consensus Thm 18`)!
(def (make-federated-gossip-stage gov
                                  (local-node-id : :string)
                                  broadcast-fn!
                                  (epoch-fn (lambda () 0))
                                  (every-events : :fixnum := 2)
                                  (stage-name : :symbol := 'federated-strategy-gossip)
                                  (trigger-pred #f)
                                  (regime-fn #f)
                                  (regime-mem #f)
                                  (anti-entropy-budget : :fixnum := 2))
  (let ((pub-cnt-b      (make-atomic-fxbox 0))
        (ae-pub-b       (make-atomic-fxbox 0))
        (neg-pub-b      (make-atomic-fxbox 0))
        (last-pub-gen-b (make-atomic-fxbox 0))
        (ae-cursor-b    (make-atomic-fxbox 0))
        (neg-q-b        (make-atomic-box '()))
        (neg-mu         (make-completion-fifo-gate 'kont-fed-neg-q))
        (ae-cap         (if (fx> anti-entropy-budget 0) anti-entropy-budget 0))
        (cad            (if (fx> every-events 1) every-events 1)))
    (.mix (.o name: stage-name
              trigger-every: cad
              should-fire?: trigger-pred
              .enqueue-negative-evidence!:
                (lambda (strat (regime-sig : :string := "") (neg-u-x100 : :integer := 70) (ev-n : :integer := 2))
                  (let ((item (list strat
                                    (if (string? regime-sig) regime-sig "")
                                    (max 50 (min 99 neg-u-x100))
                                    (max 1 ev-n))))
                    (with-completion-fifo-gate neg-mu
                      (let ((q (atomic-box-ref neg-q-b (memory-order acquire))))
                        (if (>= (length q) +max-neg-evidence-queue+)
                          #f
                          (begin (atomic-box-set! neg-q-b (cons item q) (memory-order release)) #t))))))
              .on-fire!:
                (lambda (_ctx)
                  (let* ((ctrl (if (self-evolution-controller? gov)
                                 gov
                                 (:- (.@ gov evo-controller) self-evolution-controller)))
                         (snap (self-evolution-controller-snapshot ctrl))
                         (gen  (:- (hash-get snap "generation") :fixnum))
                         (pend (hash-get snap "pending_verify"))
                         (btok (max 1 (:- (hash-get snap "baseline_tok_s") :integer)))
                         (ep   (:- (epoch-fn) :integer))
                         (last-prop #f))
                    ;; 1. Drain queued negative-evidence rollback alerts (bounded by max(1, ae-cap))
                    (let* ((neg-lim   (if (fx> ae-cap 0) ae-cap 1))
                           (neg-batch (with-completion-fifo-gate neg-mu
                                        (let lp ((xs (reverse (atomic-box-ref neg-q-b (memory-order acquire)))) (k 0) (take '()))
                                          (if (or (null? xs) (fx>= k neg-lim))
                                            (begin
                                              (atomic-box-set! neg-q-b (reverse xs) (memory-order release))
                                              (reverse take))
                                            (lp (cdr xs) (fx+ k 1) (cons (car xs) take)))))))
                      (for-each
                        (lambda (item)
                          (let* ((st   (car item))
                                 (rs   (cadr item))
                                 (nu   (caddr item))
                                 (nen  (cadddr item))
                                 (prop (seal-federated-strategy-proposal local-node-id ep st btok nu nen rs)))
                            (atomic-fxbox-fetch-add! neg-pub-b 1 (memory-order relaxed))
                            (atomic-fxbox-fetch-add! pub-cnt-b 1 (memory-order relaxed))
                            (when (procedure? broadcast-fn!) (broadcast-fn! prop))
                            (set! last-prop prop)))
                        neg-batch))
                    ;; 2. Newly confirmed generation -> publish active strategy immediately (ulp0-clean only!)
                    (cond
                     ((and (fx> gen 0) (not pend)
                           (fx> gen (atomic-fxbox-ref last-pub-gen-b (memory-order acquire))))
                      (let* ((st   (hash-get snap "active_strategy"))
                             (nms  (:- (hash-get st "name") :string))
                             (nm   (string->symbol nms))
                             (lwh  (hash-get st "lane_weights"))
                             (lw   (%sort-lane-alist
                                     (map (lambda (k) (cons (string->symbol k) (hash-get lwh k)))
                                          (hash-keys lwh))))
                             (cak  (string-append nms "@" (canonical-lane-weights-key lw)))
                             (cd   (:- (hash-get st "cooldown_epochs") :fixnum))
                             (res  (:- (hash-get st "host_reserve_bytes") :integer))
                             (ulp? (eq? (hash-get st "ulp0_clean") #t)))
                        (if (not (and ulp? (lane-weights-valid? lw) (fx> cd 0) (>= res 0)))
                          last-prop
                          (let* ((umap (hash-get snap "empirical_utility"))
                                 (emap (hash-get snap "evidence_counts"))
                                 (eu   (let ((v (and (hash-table? umap)
                                                     (or (hash-get umap cak) (hash-get umap nms)))))
                                         (if (integer? v) (max 50 (min 200 v)) 100)))
                                 (en   (let ((v (and (hash-table? emap)
                                                     (or (hash-get emap cak) (hash-get emap nms)))))
                                         (if (and (integer? v) (>= v 0)) v 0)))
                                 (rs   (let ((r (and (procedure? regime-fn) (regime-fn))))
                                         (if (string? r) r "")))
                                 (nr   (if (and regime-mem (> (string-length rs) 0))
                                         (if (.has? regime-mem .next-gossip-transition-hint)
                                           (let ((h (.call regime-mem .next-gossip-transition-hint rs)))
                                             (if (and (string? h) (not (string=? h rs))) h ""))
                                           "")
                                         ""))
                                 (dig  (compute-proposal-fnv64 local-node-id ep nm lw cd res btok ulp? eu en rs nr))
                                 (prop (make-federated-strategy-proposal
                                         local-node-id ep nm lw cd res btok ulp? dig eu en rs 1 nr)))
                            (atomic-fxbox-max! last-pub-gen-b gen)
                            (atomic-fxbox-fetch-add! pub-cnt-b 1 (memory-order relaxed))
                            (when (procedure? broadcast-fn!) (broadcast-fn! prop))
                            prop))))
                     ;; 3. Steady-state Anti-Entropy round-robin sync of confirmed regime catalog
                     ((and regime-mem (fx> ae-cap 0))
                      (let* ((all-ch (:- (.call regime-mem .list-champions) :list))
                             (n      (length all-ch)))
                        (if (fx> n 0)
                          (let* ((k    (if (fx< n ae-cap) n ae-cap))
                                 (cur  (modulo (atomic-fxbox-update/old!
                                                 ae-cursor-b
                                                 (lambda (c) (:- (modulo (+ c k) n) :fixnum)))
                                               n))
                                 (vec  (list->vector all-ch)))
                            (let lp ((i 0))
                              (when (fx< i k)
                                (let* ((ent  (vector-ref vec (modulo (+ cur i) n)))
                                       (rs   (:- (car ent) :string))
                                       (st   (cadr ent))
                                       (au   (:- (caddr ent) :integer))
                                       (cu   (max 101 (min 200 au)))
                                       (en   (let ((raw-e (if (pair? (cdddr ent)) (:- (cadddr ent) :integer) 2)))
                                               (max 1 (min 16 raw-e))))
                                       (nr   (if (.has? regime-mem .next-gossip-transition-hint)
                                               (let ((h (.call regime-mem .next-gossip-transition-hint rs)))
                                                 (if (and (string? h) (not (string=? h rs))) h ""))
                                               ""))
                                       (prop (seal-federated-strategy-proposal local-node-id ep st btok cu en rs nr)))
                                  (atomic-fxbox-fetch-add! ae-pub-b 1 (memory-order relaxed))
                                  (atomic-fxbox-fetch-add! pub-cnt-b 1 (memory-order relaxed))
                                  (when (procedure? broadcast-fn!) (broadcast-fn! prop))
                                  (set! last-prop prop))
                                (lp (fx+ i 1))))
                            last-prop)
                          last-prop)))
                     (else last-prop))))
              .snapshot:
                (lambda ()
                  (hash ("local_node_id"               local-node-id)
                        ("published_count"             (atomic-fxbox-ref pub-cnt-b (memory-order acquire)))
                        ("anti_entropy_published"      (atomic-fxbox-ref ae-pub-b (memory-order acquire)))
                        ("negative_evidence_published" (atomic-fxbox-ref neg-pub-b (memory-order acquire)))
                        ("last_published_gen"          (atomic-fxbox-ref last-pub-gen-b (memory-order acquire))))))
          CadenceStageProto.)))

(def FederatedStrategyGossipContract.
  (.o module: 'reasoning/evolution/federated-strategy-gossip
      zero-ffi?: #t
      o1-pending-len?: #t
      max-inbox-pending: +max-inbox-pending+
      max-neg-evidence-queue: +max-neg-evidence-queue+
      fresh?: federated-proposal-fresh?
      verify-proposal?: verify-federated-strategy-proposal?
      pool-admissible: pool-admissible-proposals))

(def *federated-strategy-gossip-sealed?*
  (begin
    (force-object FederatedStrategyGossipContract.)
    #t))

(def (federated-strategy-gossip-sealed?)
  *federated-strategy-gossip-sealed?*)
