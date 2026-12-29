;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Blind SRFI-226 Algebraic-Effect Verifier & Epistemic Branch Judge
;;; for Policy-Bound DAG Merges (`runtime/continuation/features/dag-effects/effects.ss`,
;;; architectural contract x architectural contract x formal contract).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO edits to `server/http-plane/features/delimited-gateway/`.
;;; Decouples verification & epistemic winner scoring from timeline mutation via
;;; two composable SRFI-226 algebraic effects:
;;;   1. `'dag/verify-branch`      `(list branch-id tip-cut meta)` -> `#t | #f`
;;;      Failed branches are pruned; if ALL candidates fail, fails closed with
;;;      `(values #f 422 'all-branches-failed-verification)` (zero unverified merge!).
;;;   2. `'dag/judge-merge-winner` `(list left-id left-cut right-id right-cut meta)`
;;;      Mirrors `EpistemicBranchJudge.` `[0, 1000]` milli-confidence & adaptive
;;;      `prune-threshold-milli`: when `confidence_milli < prune_threshold_milli`,
;;;      fires 1-shot `abort-effect-k!` returning `'pruned-low-confidence` BEFORE
;;;      touching `PolicyBoundTimelineProto.`!

(import :std/interface
        :clan/poo/object
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export make-branch-verifier-handler
        make-conjunctive-oracle-verifier-handler
        make-epistemic-merge-judge-handler
        execute-judged-dag-merge!
        (struct-out runtime-dag-effects-adapter)
        make-dag-effects-iface)

;; Algebraic effect handler for `'dag/verify-branch`.
;; `verify-fn`: `(lambda (branch-id tip-cut meta) -> boolean)`.
(def (make-branch-verifier-handler verify-fn
                                   verified-box: (ver-b #f)
                                   pruned-box: (prn-b #f))
  (cons 'dag/verify-branch
        (lambda (payload ek)
          (let* ((bid  (list-ref payload 0))
                 (tip  (list-ref payload 1))
                 (meta (list-ref payload 2))
                 (ok?  (and (procedure? verify-fn)
                            (with-catch
                              (lambda (e)
                                (display "[dag-effects] branch verifier error: " (host-console-error-port))
                                (display-exception e (host-console-error-port))
                                #f)
                              (lambda () (if (verify-fn bid tip meta) #t #f))))))
            (if ok?
              (when (atomic-box? ver-b) (atomic-box-update! ver-b (lambda (cur) (+ cur 1))))
              (when (atomic-box? prn-b) (atomic-box-update! prn-b (lambda (cur) (+ cur 1)))))
            (resume-effect-k! ek ok?)))))

;; Conjunctive multi-oracle formal verifier handler (`formal contract` adaptation,
;; e.g. `SysML v2 AND CBMC Z3 AND Lean 4`).
;; `named-oracles`: non-empty list of `(oracle-name-string . (lambda (bid tip meta) -> boolean))`.
;; Fail-closed:
;;   - Empty `named-oracles` list ALWAYS returns `#f`!
;;   - Any single oracle returning `#f` OR raising an exception fails the branch!
;;   - Optional `audit-log-box` accumulates structured per-branch oracle receipts.
(def (make-conjunctive-oracle-verifier-handler (named-oracles : :list)
                                               audit-log-box: (log-b #f)
                                               short-circuit?: (sc? #f))
  (cons 'dag/verify-branch
        (lambda (payload ek)
          (let ((bid  (list-ref payload 0))
                (tip  (list-ref payload 1))
                (meta (list-ref payload 2)))
            (if (null? named-oracles)
              (begin
                (when (atomic-box? log-b)
                  (atomic-box-update! log-b (lambda (cur) (append cur
                            (list (hash ("branch_id" bid) ("admitted" #f)
                                        ("reason" "empty-oracle-list") ("results" '())))))))
                (resume-effect-k! ek #f))
              (let lp ((xs named-oracles) (all-ok? #t) (recs '()))
                (if (or (null? xs) (and sc? (not all-ok?)))
                  (begin
                    (when (atomic-box? log-b)
                      (atomic-box-update! log-b (lambda (cur) (append cur
                                (list (hash ("branch_id" bid)
                                            ("admitted"  all-ok?)
                                            ("results"   (reverse recs))))))))
                    (resume-effect-k! ek all-ok?))
                  (let* ((pair (car xs))
                         (onm  (car pair))
                         (ofn  (cdr pair))
                         (err? #f)
                         (pass? (and (procedure? ofn)
                                     (with-catch
                                       (lambda (_) (set! err? #t) #f)
                                       (lambda () (if (ofn bid tip meta) #t #f)))))
                         (rec  (hash ("oracle" onm) ("passed" pass?) ("errored" err?))))
                    (lp (cdr xs) (and all-ok? pass?) (cons rec recs))))))))))

;; Algebraic effect handler for `'dag/judge-merge-winner`.
;; Mirrors `EpistemicBranchJudge.` (`formal contract`):
;;   `score-fn`: `(lambda (branch-id tip-cut meta) -> integer in [0, 1000])`.
;; Tie-breaking is deterministic (`left-score >= right-score` -> `'left`).
;; When `winner-conf < prune-threshold-milli`, aborts via 1-shot `abort-effect-k!`,
;; returning a structured abort hash with zero timeline side-effects!
(def (make-epistemic-merge-judge-handler score-fn
                                         (prune-threshold-milli : :fixnum := 650)
                                         pruned-abort-box: (ab-b #f))
  (cons 'dag/judge-merge-winner
        (lambda (payload ek)
          (let* ((lid   (list-ref payload 0))
                 (lcut  (list-ref payload 1))
                 (rid   (list-ref payload 2))
                 (rcut  (list-ref payload 3))
                 (meta  (list-ref payload 4))
                 (lsc   (max 0 (min 1000 (score-fn lid lcut meta))))
                 (rsc   (max 0 (min 1000 (score-fn rid rcut meta))))
                 (win   (if (>= lsc rsc) 'left 'right))
                 (wconf (if (eq? win 'left) lsc rsc)))
            (if (< wconf prune-threshold-milli)
              (begin
                (when (atomic-box? ab-b) (atomic-box-update! ab-b (lambda (cur) (+ cur 1))))
                (abort-effect-k! ek)
                (hash ("ok"                    #f)
                      ("status"                'pruned-low-confidence)
                      ("code"                  422)
                      ("left_score_milli"      lsc)
                      ("right_score_milli"     rsc)
                      ("winner_conf_milli"     wconf)
                      ("prune_threshold_milli" prune-threshold-milli)))
              (resume-effect-k!
                ek
                (hash ("winner"                win)
                      ("left_score_milli"      lsc)
                      ("right_score_milli"     rsc)
                      ("confidence_milli"      wconf)
                      ("prune_threshold_milli" prune-threshold-milli))))))))

;; Policy-blind SRFI-226 verifier-guided, judge-scored DAG merge.
;; Must run inside `with-oopp-effect-policy` installing handlers for
;; `'dag/verify-branch` and `'dag/judge-merge-winner`.
;; Behavior:
;;   - Verifies both `left-sid` and `right-sid` tips via `'dag/verify-branch`.
;;   - Both fail  -> fail-closed hash `("ok" #f) ("code" 422) ("status" 'all-branches-failed-verification)`.
;;   - One passes -> selects the verified survivor as winner (prunes failed branch's cursor,
;;                   still enforces dual-parent contract diamond policy merge when `require-both-verified?: #f`,
;;                   or rejects `422 'branch-failed-verification` when `require-both-verified?: #t`!).
;;   - Both pass  -> performs `'dag/judge-merge-winner` (may abort via 1-shot `abort-effect-k!`
;;                   if `confidence_milli < prune_threshold_milli`), then calls
;;                   `(.call tl .merge-branches! ... materialize?: mat?)`.
(def (execute-judged-dag-merge! tl cp
                                (target-sid : :string)
                                (left-sid : :string)
                                (right-sid : :string)
                                (req-domain : :integer)
                                meta: (meta (hash))
                                target-kv-tier: (tkvt #f)
                                allow-cross-policy?: (allow-cross? #f)
                                materialize?: (mat? #t)
                                require-both-verified?: (req-both? #f)
                                prune-failed-policy?: (prune-pol? #f))
  (let ((lh (.call tl .session-history left-sid))
        (rh (.call tl .session-history right-sid)))
    (if (not (and (pair? lh) (pair? rh)))
      (hash ("ok" #f) ("code" 404) ("status" 'parent-session-not-found))
      (let* ((lcut (car (reverse lh)))
             (rcut (car (reverse rh)))
             (lok? (if (perform! 'dag/verify-branch (list left-sid lcut meta)) #t #f))
             (rok? (if (perform! 'dag/verify-branch (list right-sid rcut meta)) #t #f)))
        (cond
         ((and (not lok?) (not rok?))
          (hash ("ok" #f)
                ("code" 422)
                ("status" 'all-branches-failed-verification)
                ("left_verified" #f)
                ("right_verified" #f)))
         ((and req-both? (or (not lok?) (not rok?)))
          (hash ("ok" #f)
                ("code" 422)
                ("status" 'branch-failed-verification)
                ("left_verified" lok?)
                ("right_verified" rok?)))
         ;; Single verified survivor + `prune-failed-policy?: #t`:
         ;; Isolate surviving branch from degraded/unverified LoRA adapters on the failed branch,
         ;; and persist a double-sealed `prune_edge` audit record onto `tl`!
         ((and prune-pol? (not (eq? lok? rok?)))
          (let* ((win    (if lok? 'left 'right))
                 (w-sid  (if lok? left-sid right-sid))
                 (w-hist (if lok? lh rh))
                 (w-cut  (if lok? lcut rcut))
                 (f-sid  (if lok? right-sid left-sid))
                 (f-cut  (if lok? rcut lcut))
                 (w-dom  (hash-get w-cut "domain_tag"))
                 (f-dom  (hash-get f-cut "domain_tag"))
                 (kms    (hash-get w-cut "model_spec"))
                 (kps    (hash-get w-cut "policy_seal"))
                 (pms    (hash-get f-cut "model_spec"))
                 (pps    (hash-get f-cut "policy_seal"))
                 (w-len  (length w-hist)))
            ;; Fail-closed tenant isolation on BOTH surviving and pruned tips BEFORE
            ;; mutating `tl` (covers `materialize?: #f` as well as `materialize?: #t`).
            (if (not (and (integer? req-domain) (> req-domain 0)
                          (integer? w-dom) (= w-dom req-domain)
                          (integer? f-dom) (= f-dom req-domain)))
              (hash ("ok" #f)
                    ("code" 403)
                    ("status" 'cross-tenant-prune-denied)
                    ("left_verified" lok?)
                    ("right_verified" rok?))
              (if mat?
                (let-values (((fok fcode fedge)
                              (.call tl .fork-branch! w-sid w-len target-sid req-domain)))
                  (if (not fok)
                    (hash ("ok" #f) ("code" fcode) ("status" 'prune-materialize-rejected)
                          ("detail" fedge) ("left_verified" lok?) ("right_verified" rok?))
                    (let-values (((pok pcode pedge)
                                  (.call tl .record-prune-edge!
                                         target-sid w-sid f-sid w-len req-domain
                                         kms kps pms pps)))
                      (if (not pok)
                        (hash ("ok" #f) ("code" pcode) ("status" 'prune-audit-rejected)
                              ("detail" pedge) ("left_verified" lok?) ("right_verified" rok?))
                        (hash ("ok" #t) ("code" 200) ("status" 'merged-pruned-policy)
                              ("policy_pruned"      #t)
                              ("winner_branch"      w-sid)
                              ("winner_side"        win)
                              ("pruned_branch"      f-sid)
                              ("pruned_model_spec"  pms)
                              ("pruned_policy_seal" pps)
                              ("kept_model_spec"    kms)
                              ("kept_policy_seal"   kps)
                              ("kept_bundle_seals"  (hash-get w-cut "bundle_seals"))
                              ("left_verified"      lok?)
                              ("right_verified"     rok?)
                              ("fork_edge"          fedge)
                              ("prune_edge"         pedge))))))
                (let-values (((pok pcode pedge)
                              (.call tl .record-prune-edge!
                                     target-sid w-sid f-sid w-len req-domain
                                     kms kps pms pps)))
                  (if (not pok)
                    (hash ("ok" #f) ("code" pcode) ("status" 'prune-audit-rejected)
                          ("detail" pedge) ("left_verified" lok?) ("right_verified" rok?))
                    (hash ("ok" #t) ("code" 200) ("status" 'merged-pruned-policy)
                          ("policy_pruned"      #t)
                          ("winner_branch"      w-sid)
                          ("winner_side"        win)
                          ("pruned_branch"      f-sid)
                          ("pruned_model_spec"  pms)
                          ("pruned_policy_seal" pps)
                          ("kept_model_spec"    kms)
                          ("kept_policy_seal"   kps)
                          ("kept_bundle_seals"  (hash-get w-cut "bundle_seals"))
                          ("left_verified"      lok?)
                          ("right_verified"     rok?)
                          ("prune_edge"         pedge))))))))
         (else
          (let* ((verdict
                   (cond
                    ((and lok? rok?)
                     (perform! 'dag/judge-merge-winner (list left-sid lcut right-sid rcut meta)))
                    (lok?
                     (hash ("winner" 'left) ("confidence_milli" 1000) ("pruned_branch" right-sid)))
                    (else
                     (hash ("winner" 'right) ("confidence_milli" 1000) ("pruned_branch" left-sid)))))
                 (win    (hash-get verdict "winner"))
                 (w-sid  (if (eq? win 'left) left-sid right-sid))
                 (w-cut  (if (eq? win 'left) lcut rcut))
                 (w-cur  (hash-get w-cut "cursor_tok")))
            (let-values (((mok? mcode mres)
                          (.call tl .merge-branches!
                                 target-sid left-sid right-sid req-domain cp
                                 winner-cursor: w-cur
                                 target-kv-tier: tkvt
                                 allow-cross-policy?: allow-cross?
                                 materialize?: mat?)))
              (if (not mok?)
                (hash ("ok" #f) ("code" mcode) ("status" 'merge-rejected) ("detail" mres)
                      ("verdict" verdict) ("left_verified" lok?) ("right_verified" rok?))
                (hash ("ok" #t) ("code" 200) ("status" 'merged)
                      ("winner_branch" w-sid)
                      ("winner_side" win)
                      ("left_verified" lok?)
                      ("right_verified" rok?)
                      ("verdict" verdict)
                      ("merge_node" mres)))))))))))

(defstruct runtime-dag-effects-adapter () final: #t)

(defmethod {make-branch-verifier runtime-dag-effects-adapter}
  (lambda (_self verify-fn) (make-branch-verifier-handler verify-fn)))
(defmethod {make-conjunctive-verifier runtime-dag-effects-adapter}
  (lambda (_self named-oracles) (make-conjunctive-oracle-verifier-handler named-oracles)))
(defmethod {make-merge-judge runtime-dag-effects-adapter}
  (lambda (_self score-fn) (make-epistemic-merge-judge-handler score-fn)))
(defmethod {execute-judged-merge! runtime-dag-effects-adapter}
  (lambda (_self tl cp target-sid left-sid right-sid req-domain)
    (execute-judged-dag-merge! tl cp target-sid left-sid right-sid req-domain)))

(def (make-dag-effects-iface)
  (DagEffectsIface (make-runtime-dag-effects-adapter)))
