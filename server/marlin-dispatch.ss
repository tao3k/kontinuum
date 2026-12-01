;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Marlin Graph-Engine Dispatch, Nono-Sandbox Admission, Cedar Policy Handoff,
;;; and Fencing-Epoch Receipt Reconciliation (`server/marlin-dispatch.ss`).

(import :std/sync/atomic
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/obligation-graph
                 make-obligation
                 make-obligation-graph)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/delegation-fence
                 make-capability-envelope)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/task-actor
                 make-task-actor
                 task-actor?
                 make-steering-message
                 steer-task-actor
                 complete-anchored-branch
                 enter-task-actor-detour
                 exit-task-actor-detour)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/marlin-handoff
                 make-graph-marlin-dispatch
                 graph-marlin-dispatch->c-abi-vector
                 make-marlin-execution-receipt
                 reconcile-marlin-execution-receipt)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/governed-context-bridge
                 make-graph-cedar-handoff
                 admit-graph-nono-sandbox
                 make-governed-context-trunk
                 governed-trunk-bundle->marlin-capsule-vector)
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/trust-governance)

(export marlin-dispatch-ctx
        marlin-dispatch-ctx?
        marlin-dispatch-ctx-admitted?
        marlin-dispatch-ctx-http-status
        marlin-dispatch-ctx-error-code
        marlin-dispatch-ctx-error-message
        marlin-dispatch-ctx-task-id
        marlin-dispatch-ctx-fencing-epoch
        marlin-dispatch-ctx-request-id
        marlin-dispatch-ctx-operation
        marlin-dispatch-ctx-join-node-id
        marlin-dispatch-ctx-substrate-target
        marlin-dispatch-ctx-c-abi-vector
        marlin-dispatch-ctx-capsule-vector
        marlin-dispatch-ctx-sandbox-reason
        marlin-dispatch-ctx-cedar-valid?
        marlin-dispatch-ctx-errors
        marlin-dispatch-ctx-reconcile-override-epoch
        marlin-dispatch-ctx-receipt-branch-outcomes
        evaluate-marlin-dispatch!
        finalize-marlin-dispatch!
        marlin-dispatch-ctx->error-details
        marlin-dispatch-metrics
        advance-marlin-evolution-epoch-floor!
        marlin-evolution-epoch-floor
        reset-marlin-actor-registry!)

;; Atomic observability counters for `/metrics`
(def %marlin-dispatches-admitted      (make-atomic-fxbox 0))
(def %marlin-dispatches-rejected      (make-atomic-fxbox 0))
(def %marlin-sandbox-denied           (make-atomic-fxbox 0))
(def %marlin-cedar-denied             (make-atomic-fxbox 0))
(def %marlin-stale-epoch-blocked      (make-atomic-fxbox 0))
(def %marlin-blocker-settle-blocked   (make-atomic-fxbox 0))
(def %marlin-detached-journal-blocked (make-atomic-fxbox 0))
(def %marlin-join-gate-blocked        (make-atomic-fxbox 0))
(def %marlin-receipts-reconciled      (make-atomic-fxbox 0))
(def %marlin-reconcile-stale-rejected (make-atomic-fxbox 0))

;; Live TaskActor registry (`task-id` -> `(cons actor governed-bundle)`), mutex-protected.
(def *marlin-registry-mu*            (make-mutex 'marlin-actor-registry))
(def *marlin-registry*               (make-hash-table))
(def *marlin-evolution-epoch-floor*  (make-atomic-fxbox 1))

(def (marlin-evolution-epoch-floor)
  => :fixnum
  (atomic-fxbox-ref *marlin-evolution-epoch-floor* (memory-order acquire)))

(def (advance-marlin-evolution-epoch-floor! (new-floor : :fixnum))
  => :fixnum
  (let lp ()
    (let ((cur (atomic-fxbox-ref *marlin-evolution-epoch-floor* (memory-order acquire))))
      (if (fx>= cur new-floor)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! *marlin-evolution-epoch-floor* cur new-floor) cur)
          new-floor
          (lp))))))

(def (reset-marlin-actor-registry!)
  => :void
  (mutex-lock! *marlin-registry-mu*)
  (set! *marlin-registry* (make-hash-table))
  (atomic-fxbox-set! *marlin-evolution-epoch-floor* 1 (memory-order release))
  (mutex-unlock! *marlin-registry-mu*)
  (void))

(def (marlin-dispatch-metrics)
  (mutex-lock! *marlin-registry-mu*)
  (let ((n-actors (hash-length *marlin-registry*)))
    (mutex-unlock! *marlin-registry-mu*)
    (hash ("active_task_actors" n-actors)
          ("evolution_epoch_floor" (marlin-evolution-epoch-floor))
          ("dispatches_admitted" (atomic-fxbox-ref %marlin-dispatches-admitted (memory-order acquire)))
          ("dispatches_rejected" (atomic-fxbox-ref %marlin-dispatches-rejected (memory-order acquire)))
          ("sandbox_denied" (atomic-fxbox-ref %marlin-sandbox-denied (memory-order acquire)))
          ("cedar_denied" (atomic-fxbox-ref %marlin-cedar-denied (memory-order acquire)))
          ("stale_epoch_blocked" (atomic-fxbox-ref %marlin-stale-epoch-blocked (memory-order acquire)))
          ("blocker_settlement_blocked" (atomic-fxbox-ref %marlin-blocker-settle-blocked (memory-order acquire)))
          ("detached_journal_blocked" (atomic-fxbox-ref %marlin-detached-journal-blocked (memory-order acquire)))
          ("join_gate_blocked" (atomic-fxbox-ref %marlin-join-gate-blocked (memory-order acquire)))
          ("receipts_reconciled" (atomic-fxbox-ref %marlin-receipts-reconciled (memory-order acquire)))
          ("reconcile_stale_rejected" (atomic-fxbox-ref %marlin-reconcile-stale-rejected (memory-order acquire))))))

(defstruct marlin-dispatch-ctx
  ((admitted?                :- :boolean)
   (http-status              :- :fixnum)
   (error-code               :- :string)
   (error-message            :- :string)
   (task-id                  :- :string)
   (fencing-epoch            :- :fixnum)
   (request-id               :- :string)
   (operation                :- :symbol)
   (join-node-str            :- :string)
   (substrate-target         :- :symbol)
   (scope-mode               :- :symbol)
   (detour-mode              :- :symbol)
   (c-abi-vector             :- :list)
   (capsule-vector           :- :list)
   (sandbox-admitted?        :- :boolean)
   (sandbox-reason           :- :string)
   (cedar-valid?             :- :boolean)
   (kv-prefix-digest         :- :string)
   (disclosure-depth         :- :string)
   (errors                   :- :list)
   (reconcile-override-epoch :- :fixnum)
   (receipt-branch-outcomes  :- :list))
  final: #t)

;; Compatibility accessor returning string or `#f` for join-node-id
(def (marlin-dispatch-ctx-join-node-id (ctx : marlin-dispatch-ctx))
  (using (c ctx :- marlin-dispatch-ctx)
    (if (fx> (string-length c.join-node-str) 0) c.join-node-str #f)))

(def (%opt-str (ht :~ hash-table?) (k : :string) (defv : :string))
  => :string
  (let ((v (json-get ht k)))
    (if (and (string? v) (fx> (string-length v) 0)) v defv)))

(def (%opt-bool (ht :~ hash-table?) (k : :string) (defv : :boolean))
  => :boolean
  (if (hash-key? ht k)
    (let ((v (hash-get ht k)))
      (if (boolean? v) v defv))
    defv))

(def (%opt-sym (ht :~ hash-table?) (k : :string) (defv : :symbol))
  => :symbol
  (let ((v (json-get ht k)))
    (cond
     ((symbol? v) v)
     ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
     (else defv))))

(def (%str-list-of ht (k : :string) (defv : :list))
  => :list
  (let ((v (and (hash-table? ht) (json-get ht k))))
    (if (list? v)
      (let lp ((xs v :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          (reverse acc)
          (let ((x (car xs)))
            (lp (cdr xs)
                (if (string? x) (cons x acc) acc)))))
      defv)))

(def (%sym-list-of ht (k : :string) (defv : :list))
  => :list
  (let ((v (and (hash-table? ht) (json-get ht k))))
    (if (list? v)
      (let lp ((xs v :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          (reverse acc)
          (let ((x (car xs)))
            (lp (cdr xs)
                (cond
                 ((symbol? x) (cons x acc))
                 ((and (string? x) (fx> (string-length x) 0))
                  (cons (string->symbol x) acc))
                 (else acc))))))
      defv)))

(def (%val->json-safe v)
  (cond
   ((or (boolean? v) (number? v) (string? v)) v)
   ((symbol? v) (symbol->string v))
   ((not v) #f)
   ((list? v) (map %val->json-safe v))
   ((vector? v) (map %val->json-safe (vector->list v)))
   (else (call-with-output-string (lambda (p) (write v p))))))

(def (%sha256-prefixed (s : :string))
  => :string
  (string-append "sha256:" (hex-encode (sha256 (string->utf8 s)))))

;; Detects external egress intent from Stage B's `governance.restriction_envelope.destinations`.
(def (%gov-has-external-destination? (req-obj :~ hash-table?))
  => :boolean
  (let* ((g (json-get req-obj "governance"))
         (env (and (hash-table? g) (json-get g "restriction_envelope")))
         (dests (and (hash-table? env) (json-get env "destinations"))))
    (if (list? dests)
      (let lp ((xs dests :- :list))
        => :boolean
        (cond
         ((null? xs) #f)
         ((and (string? (car xs))
               (or (string=? (car xs) "external")
                   (string=? (car xs) "internet")
                   (string=? (car xs) "public")))
          #t)
         (else (lp (cdr xs)))))
      #f)))

(def (%parse-branch-outcomes raw)
  => :list
  (if (not (list? raw))
    '()
    (let lp ((xs raw :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((it (car xs)))
          (if (hash-table? it)
            (let ((bid (json-get it "branch_id"))
                  (out (json-get it "outcome")))
              (if (and (string? bid) (fx> (string-length bid) 0)
                       (string? out)
                       (member out '("completed" "failed" "defeated" "cancelled")))
                (lp (cdr xs) (cons (cons bid (string->symbol out)) acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%make-rejected-ctx (status : :fixnum)
                         (code : :string)
                         (msg : :string)
                         (task-id : :string)
                         (fencing-epoch : :fixnum)
                         (req-id : :string)
                         (op : :symbol)
                         (join-str : :string)
                         (sub : :symbol)
                         (scope : :symbol)
                         (detour : :symbol)
                         (sbx-ok? : :boolean)
                         (sbx-rsn : :string)
                         (cedar-ok? : :boolean)
                         (errs : :list))
  => marlin-dispatch-ctx
  (atomic-fxbox-fetch-add! %marlin-dispatches-rejected 1 (memory-order relaxed))
  (make-marlin-dispatch-ctx
    #f status code msg task-id fencing-epoch req-id op join-str
    sub scope detour '() '() sbx-ok? sbx-rsn cedar-ok? "" "L0" errs -1 '()))

(def (%build-default-actor-and-bundle (task-id : :string)
                                      (md :~ hash-table?)
                                      (live-evo-epoch : :fixnum)
                                      (gov : kv-isolation-context))
  (using (g gov :- kv-isolation-context)
    (let* ((trunk-id (%opt-str md "trunk_id" (string-append "trunk:" task-id)))
           (apex-id (%opt-str md "apex_obligation_id" (string-append "apex:" task-id)))
           (cut-raw (json-get md "context_cut"))
           (cut-val (if (and (fixnum? cut-raw) (fx> cut-raw 0)) cut-raw live-evo-epoch))
           (scope-mode (%opt-sym md "scope_mode" 'project))
           (eff-scope (if (memq scope-mode '(project detached)) scope-mode 'project))
           (defeaters (%str-list-of md "active_defeaters" '()))
           (org-text (%opt-str md "org_text" (string-append "* Task " task-id "\n:PROPERTIES:\n:END:\n")))
           (caps (%sym-list-of md "capabilities" '(context-read tool-run)))
           (denied-caps (%sym-list-of md "denied_capabilities" '()))
           (egress-allowed? (%opt-bool md "egress_allowed" #f))
           (ob (make-obligation apex-id title: task-id active-defeaters: defeaters))
           (og (make-obligation-graph (string-append "og:" task-id) cut: cut-val obligations: (list ob)))
           (cap-env (make-capability-envelope g.principal
                      allowed-caps: caps
                      denied-caps: denied-caps
                      egress-allowed?: egress-allowed?))
           (bundle (make-governed-context-trunk
                     trunk-id apex-id og cap-env org-text
                     live-grant-epoch: live-evo-epoch
                     trunk-grant-live?: #t))
           (trunk (.ref bundle 'trunk))
           (scope-ids (list (string-append "domain:" g.domain)
                            (string-append "principal:" g.principal)))
           (actor (make-task-actor
                    task-id trunk scope-ids
                    title: task-id
                    scope-mode: eff-scope
                    fencing-epoch: live-evo-epoch)))
      (cons actor bundle))))

(def (%apply-actor-transitions! actor (md :~ hash-table?))
  (let* (;; 1. Optional mid-flight C4 steering (`steer: { target: "trunk" | "branch", ... }`)
         (a1
          (let ((st (json-get md "steer")))
            (if (hash-table? st)
              (let* ((tgt (%opt-sym st "target" 'trunk))
                     (mid (%opt-str st "message_id" "steer-1"))
                     (pay (%opt-str st "payload" "mid-flight-steer"))
                     (anc (let ((v (json-get st "anchor_node_id"))) (and (string? v) v)))
                     (jn  (let ((v (json-get st "join_node_id"))) (and (string? v) v)))
                     (bid (let ((v (json-get st "branch_id"))) (and (string? v) v)))
                     (sup (%opt-bool st "supersede_stale_branches" #t))
                     (rcaps (%sym-list-of st "requested_caps" '(context-read)))
                     (smsg (make-steering-message mid tgt pay
                             anchor-node-id: anc
                             join-node-id: jn
                             branch-id: bid
                             requested-caps: rcaps
                             supersede-stale-branches?: sup))
                     (sres (steer-task-actor actor smsg)))
                (if (.ref sres 'admitted?) (.ref sres 'actor) actor))
              actor)))
         ;; 2. Optional Scoped Detour enter/exit (`detour: { action: "enter"|"exit", ... }`)
         (a2
          (let ((dt (json-get md "detour")))
            (if (hash-table? dt)
              (let ((act (%opt-str dt "action" "")))
                (cond
                 ((string=? act "enter")
                  (let* ((dm (%opt-sym dt "mode" 'blocker-active))
                         (dn (%opt-str dt "node_id" "detour-1"))
                         (dres (enter-task-actor-detour a1 dm dn)))
                    (if (.ref dres 'admitted?) (.ref dres 'actor) a1)))
                 ((string=? act "exit")
                  (let* ((ek (%opt-sym dt "exit_kind" 'return-to-origin))
                         (sid (let ((v (json-get dt "sibling_task_id"))) (and (string? v) v)))
                         (eres (exit-task-actor-detour a1 ek sibling-task-id: sid)))
                    (if (.ref eres 'exited?) (.ref eres 'actor) a1)))
                 (else a1)))
              a1)))
         ;; 3. Optional pre-dispatch anchored branch outcomes
         (a3
          (let ((bos (%parse-branch-outcomes (json-get md "branch_outcomes"))))
            (let lp ((xs bos :- :list) (cur a2))
              (if (null? xs)
                cur
                (lp (cdr xs) (complete-anchored-branch cur (caar xs) outcome: (cdar xs))))))))
    a3))

;;; Evaluates an optional `"marlin_dispatch"` request payload against `TaskActor.`,
;;; `admit-graph-nono-sandbox`, `make-graph-cedar-handoff`, `make-graph-marlin-dispatch`,
;;; and `governed-trunk-bundle->marlin-capsule-vector`.
;;; Returns `#f` when the request has no `"marlin_dispatch"` key.
(def (evaluate-marlin-dispatch! (req-obj :~ hash-table?)
                                (req-id : :string)
                                (live-evo-epoch : :fixnum)
                                (gov : kv-isolation-context))
  (let ((md (json-get req-obj "marlin_dispatch")))
    (if (not (hash-table? md))
      #f
      (using (g gov :- kv-isolation-context)
        (let* ((task-id (%opt-str md "task_id" (string-append "task-" req-id)))
               (op (%opt-sym md "operation" 'execute-frontier))
               (sub (%opt-sym md "substrate_target" 'none))
               (join-raw (json-get md "join_node_id"))
               (join-node-id (and (string? join-raw) (fx> (string-length join-raw) 0) join-raw))
               (join-str (or join-node-id ""))
               (detour-raw (json-get md "detour_mode"))
               (detour-override (and (string? detour-raw) (fx> (string-length detour-raw) 0)
                                     (string->symbol detour-raw)))
               (auto-arch-explicit? (hash-key? md "auto_archive_enabled"))
               (auto-arch-val (if auto-arch-explicit?
                                (eq? (hash-get md "auto_archive_enabled") #t)
                                'auto))
               (req-epoch-raw (json-get md "fencing_epoch"))
               (req-epoch (and (fixnum? req-epoch-raw) req-epoch-raw))
               (rec-ov-raw (json-get md "reconcile_fencing_epoch"))
               (rec-ov-epoch (if (fixnum? rec-ov-raw) rec-ov-raw -1))
               (rec-bos (%parse-branch-outcomes (json-get md "receipt_branch_outcomes")))
               (eff-evo-floor (fxmax live-evo-epoch (marlin-evolution-epoch-floor)))
               (sync-evo? (%opt-bool md "sync_evolution_epoch" #f))
               ;; Fetch or create TaskActor + GovernedBundle atomically
               (pair-entry
                (begin
                  (mutex-lock! *marlin-registry-mu*)
                  (let* ((existing (hash-get *marlin-registry* task-id))
                         (base (or existing
                                   (%build-default-actor-and-bundle task-id md eff-evo-floor gov)))
                         (actor-base
                          (let ((a0 (car base)))
                            (if (and sync-evo? (fx< (:- (.ref a0 'fencing-epoch) :fixnum) eff-evo-floor))
                              (.o (:: @ a0) (fencing-epoch := eff-evo-floor))
                              a0)))
                         (actor-next (%apply-actor-transitions! actor-base md))
                         (updated (cons actor-next (cdr base))))
                    (hash-put! *marlin-registry* task-id updated)
                    (mutex-unlock! *marlin-registry-mu*)
                    updated)))
               (actor (car pair-entry))
               (bundle (cdr pair-entry))
               (live-epoch (:- (.ref actor 'fencing-epoch) :fixnum))
               (eff-scope (:- (.ref actor 'scope-mode) :symbol))
               (eff-detour (:- (or detour-override
                                   (if (.slot? actor 'detour-mode) (.ref actor 'detour-mode) 'mainline))
                               :symbol))
               ;; Nono-sandbox admission (derives untrusted-input & external-egress from governance context)
               (sbx-obj (let ((v (json-get md "sandbox"))) (and (hash-table? v) v)))
               (derived-untrusted? (eq? g.origin-role 'untrusted-data))
               (derived-egress? (%gov-has-external-destination? req-obj))
               (has-untrusted? (if (and sbx-obj (hash-key? sbx-obj "has_untrusted_input"))
                                 (eq? (hash-get sbx-obj "has_untrusted_input") #t)
                                 derived-untrusted?))
               (has-private? (if (and sbx-obj (hash-key? sbx-obj "has_private_data"))
                               (eq? (hash-get sbx-obj "has_private_data") #t)
                               #f))
               (egress-enabled? (if (and sbx-obj (hash-key? sbx-obj "egress_enabled"))
                                  (eq? (hash-get sbx-obj "egress_enabled") #t)
                                  derived-egress?))
               (egress-endorsed? (if (and sbx-obj (hash-key? sbx-obj "egress_endorsed"))
                                   (eq? (hash-get sbx-obj "egress_endorsed") #t)
                                   #f))
               (lease-valid? (if (and sbx-obj (hash-key? sbx-obj "lease_valid"))
                               (eq? (hash-get sbx-obj "lease_valid") #t)
                               #t))
               (sbx-forged-exec? (and sbx-obj (eq? (hash-get sbx-obj "runtime_executed") #t)))
               (sbx-caps (if sbx-obj (%sym-list-of sbx-obj "capabilities" '(process-run filesystem-read tmpdir))
                           '(process-run filesystem-read tmpdir)))
               (sbx-profile (.o (backend-kind := 'nono)
                                (capabilities := sbx-caps)
                                (egress-enabled? := egress-enabled?)))
               (sbx-env-dig (if sbx-obj (%opt-str sbx-obj "env_digest" (%sha256-prefixed g.composite-scope-key))
                              (%sha256-prefixed g.composite-scope-key)))
               (sbx-raw (admit-graph-nono-sandbox
                          profile: sbx-profile
                          env-digest: sbx-env-dig
                          has-untrusted-input?: has-untrusted?
                          has-private-data?: has-private?
                          egress-endorsed?: egress-endorsed?
                          lease-valid?: lease-valid?))
               (sbx-adm (if sbx-forged-exec?
                          (.o (:: @ sbx-raw) (runtime-executed? := #t))
                          sbx-raw))
               (sbx-ok? (and (.ref sbx-adm 'admitted?) (not sbx-forged-exec?) #t))
               (sbx-rsn (let ((r (.ref sbx-adm 'reason)))
                          (if (symbol? r) (symbol->string r) (if (string? r) r "sandbox-decision"))))
               ;; Cedar inert policy handoff
               (cedar-obj (let ((v (json-get md "cedar"))) (and (hash-table? v) v)))
               (cedar-forged-exec? (and cedar-obj (eq? (hash-get cedar-obj "runtime_executed") #t)))
               (cedar-handoff
                (with-catch
                  (lambda (_e)
                    (.o (kind := 'agentic-ai-lab.graph-engine.cedar-handoff.v1)
                        (policy-valid? := #f)
                        (runtime-executed? := cedar-forged-exec?)))
                  (lambda ()
                    (let* ((pid (if cedar-obj (%opt-str cedar-obj "policy_id" "")
                                  (string-append "cedar:" task-id)))
                           (psrc (if cedar-obj
                                   (let ((s (json-get cedar-obj "policy_source")))
                                     (if (string? s) s ""))
                                   (string-append "permit(principal, action, resource == \"" task-id "\");")))
                           (ch (make-graph-cedar-handoff
                                 pid psrc (or (.ref actor 'trunk-id) task-id)
                                 bound-cut: (.ref actor 'shared-context-cut)
                                 grant-epoch: live-epoch)))
                      (if cedar-forged-exec?
                        (.o (:: @ ch) (runtime-executed? := #t))
                        ch)))))
               (cedar-ok? (and (.ref cedar-handoff 'policy-valid?) (not cedar-forged-exec?) #t)))
          ;; 1. Monotonic fencing-epoch and evolution-floor check
          (cond
           ((fx< live-epoch eff-evo-floor)
            (atomic-fxbox-fetch-add! %marlin-stale-epoch-blocked 1 (memory-order relaxed))
            (%make-rejected-ctx
              409 "marlin_fencing_epoch_stale"
              (string-append "TaskActor fencing_epoch superseded by live evolution epoch: actor="
                             (number->string live-epoch) ", floor="
                             (number->string eff-evo-floor))
              task-id live-epoch req-id op join-str sub eff-scope eff-detour
              sbx-ok? sbx-rsn cedar-ok? (list "evolution-epoch-superseded")))
           ((and req-epoch (not (fx= req-epoch live-epoch)))
            (atomic-fxbox-fetch-add! %marlin-stale-epoch-blocked 1 (memory-order relaxed))
            (%make-rejected-ctx
              409 "marlin_fencing_epoch_stale"
              (string-append "Stale Marlin fencing_epoch: expected "
                             (number->string live-epoch) ", received "
                             (number->string req-epoch))
              task-id live-epoch req-id op join-str sub eff-scope eff-detour
              sbx-ok? sbx-rsn cedar-ok? (list "stale-fencing-epoch")))
           (else
            ;; 2. Pre-handoff dispatch validation & envelope construction
            (let* ((disp-res (make-graph-marlin-dispatch
                               actor
                               operation: op
                               join-node-id: join-node-id
                               detour-mode: eff-detour
                               cedar-handoff: cedar-handoff
                               sandbox-admission: sbx-adm
                               substrate-target: sub
                               request-id: req-id)))
              (if (not (.ref disp-res 'admitted?))
                (let* ((errs (:- (.ref disp-res 'errors) :list))
                       (err-strs (map (lambda (e) (if (symbol? e) (symbol->string e) "unknown-error")) errs))
                       (sbx-err? (or (memq 'sandbox-admission-denied errs)
                                     (memq 'sandbox-handoff-must-be-inert errs)))
                       (cedar-err? (or (memq 'cedar-handoff-invalid errs)
                                       (memq 'cedar-handoff-must-be-inert errs)))
                       (blocker-err? (and (memq 'blocker-detour-blocks-settlement errs) #t))
                       (detached-err? (and (memq 'detached-actor-cannot-write-project-journal errs) #t))
                       (join-err? (and (not sbx-err?) (not cedar-err?) (not blocker-err?)
                                       (not detached-err?) (eq? op 'continue-trunk)
                                       (pair? errs))))
                  (when sbx-err? (atomic-fxbox-fetch-add! %marlin-sandbox-denied 1 (memory-order relaxed)))
                  (when cedar-err? (atomic-fxbox-fetch-add! %marlin-cedar-denied 1 (memory-order relaxed)))
                  (when blocker-err? (atomic-fxbox-fetch-add! %marlin-blocker-settle-blocked 1 (memory-order relaxed)))
                  (when detached-err? (atomic-fxbox-fetch-add! %marlin-detached-journal-blocked 1 (memory-order relaxed)))
                  (when join-err? (atomic-fxbox-fetch-add! %marlin-join-gate-blocked 1 (memory-order relaxed)))
                  (let* ((http-st (cond
                                   ((or blocker-err? join-err?) 409)
                                   (else 403)))
                         (err-code (cond
                                    (sbx-err? "marlin_nono_sandbox_denied")
                                    (cedar-err? "marlin_cedar_handoff_denied")
                                    (blocker-err? "marlin_blocker_detour_blocks_settlement")
                                    (detached-err? "marlin_detached_journal_denied")
                                    (join-err? "marlin_trunk_join_blocked")
                                    (else "marlin_dispatch_rejected"))))
                    (%make-rejected-ctx
                      http-st err-code
                      (string-append "Upstream Marlin dispatch gate denied: "
                                     (if (pair? err-strs) (car err-strs) "rejected")
                                     (if sbx-err? (string-append " (" sbx-rsn ")") ""))
                      task-id live-epoch req-id op join-str sub eff-scope eff-detour
                      sbx-ok? sbx-rsn cedar-ok? err-strs)))
                ;; 3. Project C-ABI 7-slot vector + Governed Capsule 10-slot vector
                ;;    (catches `blocker-detour-must-disable-auto-archive` fail-closed!)
                (let* ((env (.ref disp-res 'envelope))
                       (c-abi-vec (graph-marlin-dispatch->c-abi-vector env))
                       (cap-res
                        (with-catch
                          (lambda (e)
                            (cons 'err (call-with-output-string (lambda (p) (display-exception e p)))))
                          (lambda ()
                            (cons 'ok
                                  (governed-trunk-bundle->marlin-capsule-vector
                                    task-id bundle
                                    actor: actor
                                    detour-mode: eff-detour
                                    auto-archive-enabled?: auto-arch-val))))))
                  (if (eq? (car cap-res) 'err)
                    (begin
                      (atomic-fxbox-fetch-add! %marlin-blocker-settle-blocked 1 (memory-order relaxed))
                      (%make-rejected-ctx
                        409 "marlin_blocker_auto_archive_denied"
                        (string-append "Upstream capsule gate denied: " (cdr cap-res))
                        task-id live-epoch req-id op join-str sub eff-scope eff-detour
                        sbx-ok? sbx-rsn cedar-ok? (list "blocker-detour-must-disable-auto-archive")))
                    (let* ((cap-vec (cdr cap-res))
                           (depth-sym (vector-ref cap-vec 3))
                           (depth-str (if (symbol? depth-sym) (symbol->string depth-sym) "L0"))
                           (kv-dig (let ((v (.ref env 'kv-prefix-digest)))
                                     (if (string? v) v ""))))
                      (atomic-fxbox-fetch-add! %marlin-dispatches-admitted 1 (memory-order relaxed))
                      (make-marlin-dispatch-ctx
                        #t 200 "" "" task-id live-epoch req-id op join-str
                        sub eff-scope eff-detour
                        (%val->json-safe c-abi-vec)
                        (%val->json-safe cap-vec)
                        sbx-ok? sbx-rsn cedar-ok? kv-dig depth-str '()
                        rec-ov-epoch rec-bos)))))))))))))

(def (marlin-dispatch-ctx->error-details (ctx : marlin-dispatch-ctx))
  (using (c ctx :- marlin-dispatch-ctx)
    (hash ("task_id" c.task-id)
          ("fencing_epoch" c.fencing-epoch)
          ("operation" (symbol->string c.operation))
          ("scope_mode" (symbol->string c.scope-mode))
          ("detour_mode" (symbol->string c.detour-mode))
          ("sandbox_admitted" c.sandbox-admitted?)
          ("sandbox_reason" c.sandbox-reason)
          ("cedar_valid" c.cedar-valid?)
          ("errors" c.errors))))

;;; Constructs a `MarlinExecutionReceipt.` from the execution outcome and
;;; reconciles it against the live `TaskActor.` in the registry.
(def (finalize-marlin-dispatch! ctx
                                (generated-text : :string)
                                (finish-reason : :symbol)
                                (live-prod-key : :string))
  (if (not (marlin-dispatch-ctx? ctx))
    #f
    (using (c ctx :- marlin-dispatch-ctx)
      (let* ((receipt-epoch (if (fx>= c.reconcile-override-epoch 0)
                              c.reconcile-override-epoch
                              c.fencing-epoch))
             (status-sym (if (memq finish-reason '(cancelled timeout oom declined))
                           'failed
                           'ok))
             (chain-hash (%sha256-prefixed
                           (string-append c.request-id "|" c.task-id "|"
                                          (number->string receipt-epoch) "|"
                                          live-prod-key "|"
                                          (symbol->string finish-reason) "|"
                                          generated-text)))
             (receipt (make-marlin-execution-receipt
                        c.request-id
                        c.task-id
                        receipt-epoch
                        status: status-sym
                        journal-epoch: receipt-epoch
                        chain-head-hash: chain-hash
                        branch-outcomes: c.receipt-branch-outcomes
                        substrate: (if (eq? c.substrate-target 'none) 'marlin-store c.substrate-target)))
             (join-id (marlin-dispatch-ctx-join-node-id c))
             (cur-floor (marlin-evolution-epoch-floor))
             (floor-superseded? (fx< receipt-epoch cur-floor))
             (rec-res
              (if floor-superseded?
                #f
                (begin
                  (mutex-lock! *marlin-registry-mu*)
                  (let* ((pair-entry (hash-get *marlin-registry* c.task-id))
                         (live-actor (and pair-entry (car pair-entry)))
                         (res (if (task-actor? live-actor)
                                (reconcile-marlin-execution-receipt
                                  live-actor receipt join-node-id: join-id)
                                #f)))
                    (when (and res (.ref res 'accepted?) pair-entry)
                      (hash-put! *marlin-registry* c.task-id (cons (.ref res 'actor) (cdr pair-entry))))
                    (mutex-unlock! *marlin-registry-mu*)
                    res))))
             (accepted? (and (not floor-superseded?) rec-res (.ref rec-res 'accepted?) #t))
             (rec-reason (cond
                          (floor-superseded? "evolution-epoch-superseded")
                          (rec-res
                           (let ((r (.ref rec-res 'reason)))
                             (if (symbol? r) (symbol->string r) "reconciled")))
                          (else "actor-missing")))
             (next-action (if (and rec-res (.slot? rec-res 'next-action))
                            (symbol->string (.ref rec-res 'next-action))
                            "rejected"))
             (join-gate (and rec-res (.slot? rec-res 'join-gate) (.ref rec-res 'join-gate)))
             (join-can-cont? (and (object? join-gate) (.slot? join-gate 'can-continue?)
                                  (.ref join-gate 'can-continue?) #t)))
        (if accepted?
          (atomic-fxbox-fetch-add! %marlin-receipts-reconciled 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %marlin-reconcile-stale-rejected 1 (memory-order relaxed)))
        (let ((ht (hash ("schema" "agentic-ai-lab.graph-engine.marlin-dispatch.v1")
                        ("receipt_schema" "agentic-ai-lab.graph-engine.marlin-receipt.v1")
                        ("task_id" c.task-id)
                        ("request_id" c.request-id)
                        ("operation" (symbol->string c.operation))
                        ("substrate_target" (symbol->string c.substrate-target))
                        ("scope_mode" (symbol->string c.scope-mode))
                        ("detour_mode" (symbol->string c.detour-mode))
                        ("fencing_epoch" c.fencing-epoch)
                        ("receipt_fencing_epoch" receipt-epoch)
                        ("kv_prefix_digest" c.kv-prefix-digest)
                        ("disclosure_depth" c.disclosure-depth)
                        ("sandbox_admitted" c.sandbox-admitted?)
                        ("sandbox_reason" c.sandbox-reason)
                        ("cedar_valid" c.cedar-valid?)
                        ("c_abi_vector" c.c-abi-vector)
                        ("capsule_vector" c.capsule-vector)
                        ("chain_head_hash" chain-hash)
                        ("receipt_status" (symbol->string status-sym))
                        ("reconciled" accepted?)
                        ("reconciliation_reason" rec-reason)
                        ("next_action" next-action))))
          (when join-id
            (hash-put! ht "join_node_id" join-id)
            (hash-put! ht "join_can_continue" join-can-cont?))
          ht)))))
