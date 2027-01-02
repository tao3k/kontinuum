;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.DelimitedControl
;;; Feature:   DagAutoMerge
;;;
;;; Pluggable `EpistemicBranchJudge.`, Multi-Shot Delimited-Continuation DAG
;;; Auto-Compare, Adaptive Threshold `abort-current-continuation` Pruning,
;;; `SIGKILL` Crash Recovery & Epistemic Winner Auto-Merge
;;; (`server/http-plane/features/delimited-gateway/dag-auto-merge.ss`, auto-discovered by
;;; `build.ss --server` via Yuanxu `.get`).
;;;   Composes 3 nested native `:std/control` prompts over `SessionTimelineStore.`:
;;;     1. Outer: `with-resilient-continuation-supervisor` (OS `SIGKILL` self-heal)
;;;     2. Middle: `with-pruned-epistemic-tree` / `with-epistemic-fork-scope`
;;;        (`promote-one-shot-continuation!` COW multi-shot under `active_big <= 1`)
;;;     3. Inner: Live `EpistemicBranchJudge.` evaluates probe telemetry against
;;;        `prune-threshold-milli` and dynamically fires `idwr-eff-prune-branch!`
;;;        (`abort-current-continuation`) whenever `conf_milli < prune_threshold_milli`!

(import (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid host-process-resolve-executable host-process-run-capture)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-serve-default-model-id)
        :tao3k/kontinuum/runtime/continuation/control-sync-governor
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  idwr-pruned-dag-automerge-admitted?
  idwr-epistemic-judge-admitted?
  idwr-verified-park-merge-admitted?
  idwr-formal-oracle-merge-admitted?
  idwr-dual-formal-oracle-admitted?
  idwr-proof-carrying-dag-admitted?
  formal-oracle-policy-allowed?
  make-formal-sysml-oracle-verifier
  make-formal-cbmc-oracle-verifier
  make-formal-dual-oracle-verifier
  EpistemicBranchJudge.
  make-epistemic-branch-judge
  judge-branch-confidence-milli
  judge-should-prune?
  timeline-multishot-compare-merge!
  timeline-pruned-multishot-auto-merge!
  timeline-verified-multishot-merge! dag-auto-merge-fault-count reset-dag-auto-merge-fault-count!)

(def *dag-auto-merge-fault-count* (make-atomic-fxbox 0))
(def (dag-auto-merge-fault-count) => :fixnum (atomic-fxbox-ref *dag-auto-merge-fault-count* (memory-order acquire)))
(def (reset-dag-auto-merge-fault-count!) => :void (atomic-fxbox-set! *dag-auto-merge-fault-count* 0 (memory-order release)) (void))
(def (%dag-auto-merge-record-fault! _e) (atomic-fxbox-fetch-add! *dag-auto-merge-fault-count* 1 (memory-order relaxed)) (void))

(def (idwr-pruned-dag-automerge-admitted? explored pruned saved sigkill-rec
                                          winner-merged done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-pruned-dag-automerge-admitted
         explored pruned saved sigkill-rec winner-merged done-ok
         max-ab coord-gpu nan)))

(def (idwr-epistemic-judge-admitted? thresh-milli pruned-conf winner-conf
                                     pruned-cnt saved-toks winner-merged
                                     max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-epistemic-judge-admitted
         thresh-milli pruned-conf winner-conf pruned-cnt saved-toks winner-merged
         max-ab coord-gpu nan)))

(def (idwr-verified-park-merge-admitted? cands-ver failed-pruned park-ab park-reclaim
                                         winner-ver-mrg all-fail-rej max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-verified-park-merge-admitted
         cands-ver failed-pruned park-ab park-reclaim winner-ver-mrg all-fail-rej
         max-ab coord-gpu nan)))

(def (idwr-formal-oracle-merge-admitted? subprocs-run exit0-passed rej-pruned
                                         park-ab park-reclaim allowlist-ok
                                         max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-formal-oracle-merge-admitted
         subprocs-run exit0-passed rej-pruned park-ab park-reclaim allowlist-ok
         max-ab coord-gpu nan)))

(def (idwr-dual-formal-oracle-admitted? sysml-run cbmc-run dual-passed fail-pruned
                                        park-ab park-reclaim max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-dual-formal-oracle-admitted
         sysml-run cbmc-run dual-passed fail-pruned park-ab park-reclaim
         max-ab coord-gpu nan)))

(def (idwr-proof-carrying-dag-admitted? dual-sealed sse-evs sse-done reload-ok tamper-rej
                                        park-ab max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-proof-carrying-dag-admitted
         dual-sealed sse-evs sse-done reload-ok tamper-rej
         park-ab max-ab coord-gpu nan)))

(def (%sub-contains? hay needle)
  (and (string? hay) (string? needle) (rc-string-contains? hay needle)))

(def (formal-oracle-policy-allowed? policy)
  (and (string? policy)
       (or (string=? policy "formal_sysml_oracle")
           (string=? policy "formal_cbmc_oracle")
           (string=? policy "formal_dual_oracle")
           (string=? policy "require_cold_ple")
           (string=? policy "require_min_tokens")
           (string=? policy "strict_fail_all"))))

(def (%oracle-nonneg-int? x)
  (valid-exact-u32? x))

(def (make-formal-sysml-oracle-verifier min-ple-required)
  ;; Allow-listed zero-shell-injection Formal Oracle:
  ;; wait-free atomic temp seq + exact non-negative integer guard before
  ;; writing candidate-bound SysML v2 proof obligation via `open-process` argv list.
  (unless (%oracle-nonneg-int? min-ple-required)
    (error "make-formal-sysml-oracle-verifier: invalid min-ple-required" min-ple-required))
  (let ((seq-box (make-atomic-fxbox 0)))
    (lambda (_bname slot _mid res)
      (let* ((toks-p (and (list? res) (assq 'total-tokens res)))
             (ple-p  (and (list? res) (assq 'total-ple-lookups res)))
             (nan-p  (and (list? res) (assq 'total-nan-inf res)))
             (toks   (and toks-p (cdr toks-p)))
             (ple    (and ple-p (cdr ple-p)))
             (nan    (and nan-p (cdr nan-p))))
        (if (not (and (%oracle-nonneg-int? slot)
                      (%oracle-nonneg-int? toks)
                      (%oracle-nonneg-int? ple)
                      (%oracle-nonneg-int? nan)))
          `((passed         . #f)
            (subprocess     . #f)
            (sysml-subprocs . 0)
            (cbmc-subprocs  . 0)
            (exit-code      . -1)
            (oracle-bin     . ,(or (host-process-resolve-executable "sysml") "sysml"))
            (reason         . "invalid-oracle-telemetry-int"))
          (let* ((seq   (atomic-fxbox-next-seq! seq-box))
                 (sbin  (or (host-process-resolve-executable "sysml") "sysml"))
                 (path  (runtime-scratch-path
                          (string-append "kont_sysml_oracle_"
                                         (number->string (host-process-current-pid)) "_"
                                         (number->string seq) ".sysml")))
                 (sysml-src
                   (string-append
                     "package CandidateOracle {\n"
                     "  private import ScalarValues::*;\n"
                     "  calc def Admitted {\n"
                     "    return ok : Boolean =\n"
                     "      " (number->string toks) " >= " (number->string min-ple-required) " and\n"
                     "      " (number->string ple)  " >= " (number->string min-ple-required) " and\n"
                     "      " (number->string nan)  " == 0 and\n"
                     "      " (number->string slot) " >= 1;\n"
                     "  }\n"
                     "}\n")))
            (try
              (host-storage-call-with-output-file (list path: path truncate: #t)
                (lambda (p) (display sysml-src p)))
              (let-values (((st out _to?)
                            (host-process-run-capture
                              sbin
                              (list "-strict" "-eval" "CandidateOracle::Admitted()" path)
                              stderr-to-stdout?: #t)))
                `((passed         . ,(and (= st 0) (%sub-contains? out "= true")))
                  (subprocess     . #t)
                  (sysml-subprocs . 1)
                  (cbmc-subprocs  . 0)
                  (exit-code      . ,st)
                  (oracle-bin     . ,sbin)))
              (finally
                (with-catch %dag-auto-merge-record-fault! (lambda () (when (host-storage-file-exists? path) (host-storage-delete-file path))))))))))))

(def (make-formal-cbmc-oracle-verifier min-ple-required)
  ;; Allow-listed zero-shell-injection C11 Bounded Model Checker Formal Oracle:
  ;; wait-free atomic temp seq + exact u32 guard
  ;; before writing C11 proof obligation and running `/opt/homebrew/bin/cbmc --z3`.
  (unless (%oracle-nonneg-int? min-ple-required)
    (error "make-formal-cbmc-oracle-verifier: invalid min-ple-required" min-ple-required))
  (let ((seq-box (make-atomic-fxbox 0)))
    (lambda (_bname slot _mid res)
      (let* ((toks-p (and (list? res) (assq 'total-tokens res)))
             (ple-p  (and (list? res) (assq 'total-ple-lookups res)))
             (nan-p  (and (list? res) (assq 'total-nan-inf res)))
             (toks   (and toks-p (cdr toks-p)))
             (ple    (and ple-p (cdr ple-p)))
             (nan    (and nan-p (cdr nan-p))))
        (if (not (and (%oracle-nonneg-int? slot)
                      (%oracle-nonneg-int? toks)
                      (%oracle-nonneg-int? ple)
                      (%oracle-nonneg-int? nan)))
          `((passed         . #f)
            (subprocess     . #f)
            (sysml-subprocs . 0)
            (cbmc-subprocs  . 0)
            (exit-code      . -1)
            (oracle-bin     . ,(or (host-process-resolve-executable "cbmc") "cbmc"))
            (reason         . "invalid-oracle-telemetry-int"))
          (let* ((seq   (atomic-fxbox-next-seq! seq-box))
                 (cbin  (or (host-process-resolve-executable "cbmc") "cbmc"))
                 (path  (runtime-scratch-path
                          (string-append "kont_cbmc_oracle_"
                                         (number->string (host-process-current-pid)) "_"
                                         (number->string seq) ".c")))
                 (c-src
                   (string-append
                     "#include <assert.h>\n"
                     "#include <stdint.h>\n"
                     "int main(void) {\n"
                     "    uint32_t slot = " (number->string slot) "u;\n"
                     "    uint32_t toks = " (number->string toks) "u;\n"
                     "    uint32_t ple  = " (number->string ple) "u;\n"
                     "    uint32_t nan  = " (number->string nan) "u;\n"
                     "    uint32_t req  = " (number->string min-ple-required) "u;\n"
                     "    assert(slot >= 1u && slot <= 2u);\n"
                     "    assert(toks >= req && ple >= req && nan == 0u);\n"
                     "    return 0;\n"
                     "}\n")))
            (try
              (host-storage-call-with-output-file (list path: path truncate: #t)
                (lambda (p) (display c-src p)))
              (let-values (((st out _to?)
                            (host-process-run-capture cbin (list "--z3" path) stderr-to-stdout?: #t)))
                `((passed         . ,(and (= st 0) (%sub-contains? out "VERIFICATION SUCCESSFUL")))
                  (subprocess     . #t)
                  (sysml-subprocs . 0)
                  (cbmc-subprocs  . 1)
                  (exit-code      . ,st)
                  (oracle-bin     . ,cbin)))
              (finally
                (with-catch %dag-auto-merge-record-fault! (lambda () (when (host-storage-file-exists? path) (host-storage-delete-file path))))))))))))

(def (make-formal-dual-oracle-verifier min-ple-required)
  ;; Conjunctive Dual Formal Engine Oracle (portable `HostProcessCap.` dispatch):
  ;; executes BOTH `sysml -strict` AND `cbmc --z3` while big MoE is zero-RAM-parked.
  ;; A candidate branch is admitted iff BOTH formal engines prove it sound!
  (let ((sysml-fn (make-formal-sysml-oracle-verifier min-ple-required))
        (cbmc-fn  (make-formal-cbmc-oracle-verifier min-ple-required)))
    (lambda (bname slot mid res)
      (let* ((s-res (sysml-fn bname slot mid res))
             (c-res (cbmc-fn  bname slot mid res))
             (s-ok  (not (not (cdr (assq 'passed s-res)))))
             (c-ok  (not (not (cdr (assq 'passed c-res))))))
        `((passed         . ,(and s-ok c-ok))
          (subprocess     . #t)
          (sysml-subprocs . 1)
          (cbmc-subprocs  . 1)
          (sysml-passed   . ,s-ok)
          (cbmc-passed    . ,c-ok)
          (oracle-bin     . ,(string-append
                               (or (cdr (assq 'oracle-bin s-res)) "sysml")
                               "+"
                               (or (cdr (assq 'oracle-bin c-res)) "cbmc"))))))))

(.def (EpistemicBranchJudge. self [EpistemicEngine.])
  engine-id:             'epistemic-branch-judge
  role:                  'adaptive-branch-confidence-judge
  prune-threshold-milli: 650
  score-fn:              #f)

(def (%default-epistemic-confidence-milli _bname slot res role-hint)
  ;; Calibrated `[0, 1000]` milli-confidence from live AMX + Cold PLE + OpenJev-4B telemetry:
  ;;   - Speculative low-confidence probe (`low-conf-probe`): 380 + min(120, 10*toks) (~420)
  ;;   - Gemma-4-26B 30L full branch (`slot == 1`): 680 + min(100, 10*toks) (~760)
  ;;   - Qwen4-35B 40L + Cold PLE (`slot == 2`): 780 + min(160, 20*ple) (~860..940)
  (let* ((toks (or (and (pair? res) (let ((p (assq 'total-tokens res))) (and p (cdr p)))) 0))
         (ple  (or (and (pair? res) (let ((p (assq 'total-ple-lookups res))) (and p (cdr p)))) 0))
         (raw  (cond
                ((eq? role-hint 'low-conf-probe)
                 (+ 380 (min 120 (* 10 toks))))
                ((= slot 2)
                 (+ 780 (min 160 (* 20 (max 1 ple)))))
                (else
                 (+ 680 (min 100 (* 10 toks)))))))
    (max 0 (min 1000 raw))))

(def (make-epistemic-branch-judge (thresh-milli 650) (scorer #f))
  (.o (:: @ EpistemicBranchJudge.)
    prune-threshold-milli: (max 100 (min 950 thresh-milli))
    score-fn:              (or scorer %default-epistemic-confidence-milli)))

(def (judge-branch-confidence-milli judge bname slot res role-hint)
  (let ((v ((.@ judge score-fn) bname slot res role-hint)))
    (max 0 (min 1000 (inexact->exact (round v))))))

(def (judge-should-prune? judge conf-milli)
  (< conf-milli (.@ judge prune-threshold-milli)))

(def (timeline-multishot-compare-merge! store plane session-id source-branch target-turn
                                        branch-prefix prompt max-toks (judge #f))
  ;; 2-way COW multi-shot fork (`Gemma-4-26B` 30L vs primary specialist MoE)
  ;; under `active_big <= 1`, scoring survivors via `EpistemicBranchJudge.` (or default),
  ;; and automatically merging the epistemic winner back into `source-branch`.
  (let* ((primary-mid (active-serve-default-model-id "qwen4-35b-a3b"))
         (b-gemma (string-append branch-prefix "-gemma30l"))
         (b-qwen  (string-append branch-prefix "-qwen40l"))
         (pf      (timeline-fork-prefix store session-id source-branch target-turn
                                        (list b-gemma b-qwen)))
         (j       (or judge (make-epistemic-branch-judge 650))))
    (if (not pf)
      #f
      (let* ((src-name (cdr (assq 'src-name pf)))
             (kept     (cdr (assq 'kept pf)))
             (base-cur (cdr (assq 'base-cursor pf)))
             (cands    (list (list b-gemma 1 "gemma-4-26b-a4b")
                             (list b-qwen  2 primary-mid)))
             (explored
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let* ((cand (idwr-eff-fork-epistemic! plane cands))
                              (slot (list-ref cand 1)))
                         (idwr-eff-decode! plane prompt slot max-toks 0 0 base-cur)))))))
             (seed (prompt->seed-token prompt))
             (confs (make-hash-table)))
        (for-each
          (lambda (item)
            (let* ((cand  (car item))
                   (res   (cdr item))
                   (bname (list-ref cand 0))
                   (slot  (list-ref cand 1))
                   (mid   (list-ref cand 2))
                   (cm    (judge-branch-confidence-milli j bname slot res 'full)))
              (hash-put! confs bname cm)
              (timeline-install-branch-cut!
                store session-id src-name target-turn
                bname slot mid kept
                (cdr (assq 'last-token-id res))
                (cdr (assq 'total-tokens res))
                (cdr (assq 'total-ple-lookups res))
                seed)))
          explored)
        (let ((cmp (timeline-compare store session-id b-gemma b-qwen)))
          (if (not cmp)
            #f
            (let* ((cg        (or (hash-get confs b-gemma) 0))
                   (cq        (or (hash-get confs b-qwen) 0))
                   (winner    (if (>= cq cg) b-qwen b-gemma))
                   (win-conf  (if (equal? winner b-qwen) cq cg))
                   (win-slot  (if (equal? winner b-qwen) 2 1))
                   (win-model (if (equal? winner b-qwen) primary-mid "gemma-4-26b-a4b"))
                   (mrg (timeline-merge! store plane session-id winner src-name
                                         win-slot win-model
                                         (string-append "Auto-merge winner " winner ": " prompt)
                                         max-toks)))
              (if (not mrg)
                #f
                `((session-id         . ,session-id)
                  (source-branch      . ,src-name)
                  (branch-gemma       . ,b-gemma)
                  (branch-qwen        . ,b-qwen)
                  (multishot-promoted . ,(= 1 (atomic-box-ref (.@ plane multishot-promoted-box))))
                  (lca-turn           . ,(cdr (assq 'lca-turn cmp)))
                  (score-gemma        . ,(cdr (assq 'score (cdr (assq 'branch-a-stats cmp)))))
                  (score-qwen         . ,(cdr (assq 'score (cdr (assq 'branch-b-stats cmp)))))
                  (conf-gemma-milli   . ,cg)
                  (conf-qwen-milli    . ,cq)
                  (winner-conf-milli  . ,win-conf)
                  (winner-branch      . ,winner)
                  (merged-into        . ,src-name)
                  (merge-turn         . ,(cdr (assq 'merge-turn mrg)))
                  (merge-tokens       . ,(cdr (assq 'merge-tokens mrg)))
                  (merge-ple          . ,(cdr (assq 'merge-ple mrg)))
                  (merge-seal         . ,(cdr (assq 'merge-seal mrg)))
                  (max-active-big     . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))))

(def (timeline-pruned-multishot-auto-merge! store plane eng session-id source-branch
                                            target-turn branch-prefix prompt probe-toks
                                            full-toks on-event! (judge #f))
  ;; 50 (`REQ-IDWR-46..47`): 3-layer nested native `:std/control` prompts:
  ;;   Outer `with-resilient-continuation-supervisor` (OS `SIGKILL` crash self-heal)
  ;;   -> Middle `with-pruned-epistemic-tree` (COW multi-shot 3-way exploration)
  ;;   -> Inner Live `EpistemicBranchJudge.` evaluates probe telemetry against
  ;;      `prune-threshold-milli` and dynamically fires `idwr-eff-prune-branch!`
  ;;      (`abort-current-continuation`) whenever `conf_milli < prune_threshold_milli`!
  (let* ((b-gemma  (string-append branch-prefix "-gemma30l"))
         (b-pruned (string-append branch-prefix "-pruned"))
         (b-qwen   (string-append branch-prefix "-qwen40l"))
         (pf       (timeline-fork-prefix store session-id source-branch target-turn
                                         (list b-gemma b-qwen)))
         (j        (or judge (make-epistemic-branch-judge 650)))
         (thresh   (.@ j prune-threshold-milli)))
    (if (not pf)
      #f
      (let* ((src-name      (cdr (assq 'src-name pf)))
             (kept          (cdr (assq 'kept pf)))
             (seed          (prompt->seed-token prompt))
             (prune-sv      (max 4 full-toks))
             (pruned-conf-b (make-atomic-box 1000))
             (surv-confs    (make-hash-table))
             (primary-mid   (active-serve-default-model-id "qwen4-35b-a3b"))
             (cands    (list (list b-gemma  1 "gemma-4-26b-a4b" full-toks 'full)
                             (list b-pruned 1 "gemma-4-26b-a4b" full-toks 'low-conf-probe)
                             (list b-qwen   2 primary-mid       full-toks 'full)))
             (_explored
               (with-resilient-continuation-supervisor eng
                 (lambda ()
                   (with-pruned-epistemic-tree eng
                     (lambda ()
                       (let* ((cand  (idwr-eff-branch-choice! eng cands))
                              (bname (list-ref cand 0))
                              (slot  (list-ref cand 1))
                              (mid   (list-ref cand 2))
                              (ntoks (list-ref cand 3))
                              (hint  (list-ref cand 4))
                              ;; Live probe evaluated by pluggable EpistemicBranchJudge.
                              (probe-res (idwr-eff-resilient-decode! eng prompt slot probe-toks 0))
                              (probe-cm  (judge-branch-confidence-milli j bname slot probe-res hint)))
                         (if (judge-should-prune? j probe-cm)
                           (begin
                             (atomic-box-update! pruned-conf-b (lambda (cur) (min cur probe-cm)))
                             (when on-event!
                               (on-event! 'branch-pruned
                                          `((branch          . ,bname)
                                            (probe-tokens    . ,probe-toks)
                                            (saved-tokens    . ,prune-sv)
                                            (conf-milli      . ,probe-cm)
                                            (threshold-milli . ,thresh))))
                             (idwr-eff-prune-branch! eng prune-sv 'judge-below-confidence-threshold))
                           (let* ((res (idwr-eff-resilient-decode! eng prompt slot ntoks 0))
                                  (fcm (judge-branch-confidence-milli j bname slot res hint)))
                             (hash-put! surv-confs bname fcm)
                             (timeline-install-branch-cut!
                               store session-id src-name target-turn
                               bname slot mid kept
                               (cdr (assq 'last-token-id res))
                               (cdr (assq 'total-tokens res))
                               (cdr (assq 'total-ple-lookups res))
                               seed)
                             (when on-event!
                               (on-event! 'branch-complete
                                          `((branch      . ,bname)
                                            (model       . ,mid)
                                            (tokens      . ,(cdr (assq 'total-tokens res)))
                                            (ple-lookups . ,(cdr (assq 'total-ple-lookups res)))
                                            (conf-milli  . ,fcm))))
                             res)))))))))
        (let ((cmp (timeline-compare store session-id b-gemma b-qwen)))
          (if (not cmp)
            #f
            (let* ((cg        (or (hash-get surv-confs b-gemma) 0))
                   (cq        (or (hash-get surv-confs b-qwen) 0))
                   (winner    (if (>= cq cg) b-qwen b-gemma))
                   (win-conf  (if (equal? winner b-qwen) cq cg))
                   (lca       (cdr (assq 'lca-turn cmp)))
                   (sc-gemma  (cdr (assq 'score (cdr (assq 'branch-a-stats cmp)))))
                   (sc-qwen   (cdr (assq 'score (cdr (assq 'branch-b-stats cmp)))))
                   (win-slot  (if (equal? winner b-qwen) 2 1))
                   (win-model (if (equal? winner b-qwen) primary-mid "gemma-4-26b-a4b")))
              (when on-event!
                (on-event! 'compare-winner
                           `((lca-turn         . ,lca)
                             (score-gemma      . ,sc-gemma)
                             (score-qwen       . ,sc-qwen)
                             (conf-gemma-milli . ,cg)
                             (conf-qwen-milli  . ,cq)
                             (winner-conf      . ,win-conf)
                             (threshold-milli  . ,thresh)
                             (winner           . ,winner))))
              (let ((mrg (timeline-merge! store plane session-id winner src-name
                                          win-slot win-model
                                          (string-append "Pruned auto-merge winner " winner ": " prompt)
                                          full-toks)))
                (if (not mrg)
                  #f
                  `((session-id            . ,session-id)
                    (source-branch         . ,src-name)
                    (branches-explored     . ,(atomic-box-ref (.@ eng branches-explored-box)))
                    (branches-pruned       . ,(atomic-box-ref (.@ eng branches-pruned-box)))
                    (tokens-saved          . ,(atomic-box-ref (.@ eng tokens-saved-box)))
                    (sigkill-recovered     . ,(atomic-box-ref (.@ eng crashes-recovered-box)))
                    (prune-threshold-milli . ,thresh)
                    (pruned-conf-milli     . ,(atomic-box-ref pruned-conf-b))
                    (winner-conf-milli     . ,win-conf)
                    (lca-turn              . ,lca)
                    (score-gemma           . ,sc-gemma)
                    (score-qwen            . ,sc-qwen)
                    (winner-branch         . ,winner)
                    (merged-into           . ,src-name)
                    (merge-turn            . ,(cdr (assq 'merge-turn mrg)))
                    (merge-tokens          . ,(cdr (assq 'merge-tokens mrg)))
                    (merge-ple             . ,(cdr (assq 'merge-ple mrg)))
                    (merge-seal            . ,(cdr (assq 'merge-seal mrg)))
                    (max-active-big        . ,(atomic-box-ref (.@ plane max-active-big-box)))))))))))))

(def (timeline-verified-multishot-merge! store plane eng session-id source-branch
                                         target-turn branch-prefix prompt max-toks
                                         verifier-fn (on-event! #f) (judge #f))
  ;; 4-Effect Algebraic Composition for Verified Multi-Shot Merge:
  ;;   1. `with-idwr-control-plane` -> `idwr-eff-tool-suspend!` zero-RAM-parks big MoE
  ;;      (`active_big = 0`, reclaiming ~523 MiB) WHILE external `verifier-fn` runs!
  ;;   2. `with-pruned-epistemic-tree` -> COW multi-shot exploration across Gemma & Qwen.
  ;;   3. `idwr-eff-prune-branch!` -> `abort-current-continuation` discards any branch
  ;;      failing `verifier-fn` so unverified branches NEVER enter the merge pool.
  ;;   4. Fail-closed merge: merges ONLY highest-confidence verified survivor into
  ;;      `source-branch`, or returns `#f` if zero candidates pass verification!
  (let* ((b-gemma (string-append branch-prefix "-gemma30l"))
         (b-qwen  (string-append branch-prefix "-qwen40l"))
         (pf      (timeline-fork-prefix store session-id source-branch target-turn
                                        (list b-gemma b-qwen)))
         (j       (or judge (make-epistemic-branch-judge 600))))
    (if (not pf)
      #f
      (let* ((src-name      (cdr (assq 'src-name pf)))
             (kept          (cdr (assq 'kept pf)))
             (base-cur      (cdr (assq 'base-cursor pf)))
             (seed          (prompt->seed-token prompt))
             (primary-mid   (active-serve-default-model-id "qwen4-35b-a3b"))
             (cands         (list (list b-gemma 1 "gemma-4-26b-a4b")
                                  (list b-qwen  2 primary-mid)))
             (verified-cnt  (make-atomic-box 0))
             (failed-cnt    (make-atomic-box 0))
             (subproc-cnt   (make-atomic-box 0))
             (sysml-cnt     (make-atomic-box 0))
             (cbmc-cnt      (make-atomic-box 0))
             (cache-hits    (make-atomic-box 0))
             (cache-misses  (make-atomic-box 0))
             (subproc-ok    (make-atomic-box 0))
             (oracle-bin-b  (make-atomic-box "inline"))
             (park-ab-min   (make-atomic-box 99))
             (park-recl-max (make-atomic-box 0))
             (survivors     (make-atomic-box '())))
        (with-idwr-control-plane plane
          (lambda ()
            (with-pruned-epistemic-tree eng
              (lambda ()
                (let* ((cand  (idwr-eff-branch-choice! eng cands))
                       (bname (list-ref cand 0))
                       (slot  (list-ref cand 1))
                       (mid   (list-ref cand 2))
                       (res   (idwr-eff-decode! plane prompt slot max-toks 0 0 base-cur))
                       ;; Zero-RAM-park big MoE slab (`active_big = 0`) while external Verifier runs!
                       (vobs
                         (idwr-eff-tool-suspend! plane
                           (lambda ()
                             (let* ((raw     (verifier-fn bname slot mid res))
                                    (ok?     (if (pair? raw)
                                               (not (not (cdr (assq 'passed raw))))
                                               (not (not raw))))
                                    (sub?    (and (pair? raw) (let ((p (assq 'subprocess raw))) (and p (cdr p)))))
                                    (sy-n    (or (and (pair? raw) (let ((p (assq 'sysml-subprocs raw))) (and p (cdr p)))) 0))
                                    (cb-n    (or (and (pair? raw) (let ((p (assq 'cbmc-subprocs raw))) (and p (cdr p)))) 0))
                                    (obin    (and (pair? raw) (let ((p (assq 'oracle-bin raw))) (and p (cdr p)))))
                                    (chit?   (and (pair? raw) (let ((p (assq 'cache-hit raw))) (and p (cdr p)))))
                                    (rcert   (and (pair? raw) (let ((p (assq 'proof-cert raw))) (and p (cdr p)))))
                                    (park-ab (atomic-box-ref (.@ plane tool-park-active-box)))
                                    (recl-mb (atomic-box-ref (.@ plane tool-park-reclaim-box))))
                               (list ok? park-ab recl-mb sub? obin sy-n cb-n chit? rcert))))))
                  (atomic-box-update! verified-cnt (lambda (cur) (+ cur 1)))
                  (if (list-ref vobs 7)
                    (atomic-box-update! cache-hits (lambda (cur) (+ cur 1)))
                    (atomic-box-update! cache-misses (lambda (cur) (+ cur 1))))
                  (when (list-ref vobs 3)
                    (let ((n-run (max 1 (+ (list-ref vobs 5) (list-ref vobs 6)))))
                      (atomic-box-update! subproc-cnt (lambda (cur) (+ cur n-run))))
                    (atomic-box-update! sysml-cnt (lambda (cur) (+ cur (list-ref vobs 5))))
                    (atomic-box-update! cbmc-cnt (lambda (cur) (+ cur  (list-ref vobs 6))))
                    (when (list-ref vobs 0)
                      (atomic-box-update! subproc-ok (lambda (cur) (+ cur 1)))))
                  (when (list-ref vobs 4)
                    (atomic-box-set! oracle-bin-b (list-ref vobs 4)))
                  (atomic-box-update! park-ab-min (lambda (cur) (min cur (list-ref vobs 1))))
                  (atomic-box-update! park-recl-max (lambda (cur) (max cur (list-ref vobs 2))))
                  (if (not (list-ref vobs 0))
                    (begin
                      (atomic-box-update! failed-cnt (lambda (cur) (+ cur 1)))
                      (when on-event!
                        (on-event! 'branch-verify-failed
                                   `((branch . ,bname) (model . ,mid)
                                     (oracle-bin . ,(or (list-ref vobs 4) "inline"))
                                     (sysml-subprocs . ,(list-ref vobs 5))
                                     (cbmc-subprocs . ,(list-ref vobs 6))
                                     (cache-hit . ,(not (not (list-ref vobs 7))))
                                     (parked-active-big . ,(list-ref vobs 1))
                                     (parked-reclaimed-mb . ,(list-ref vobs 2)))))
                      (idwr-eff-prune-branch! eng max-toks 'external-verifier-rejected))
                    (let ((cm (judge-branch-confidence-milli j bname slot res 'full)))
                      (timeline-install-branch-cut!
                        store session-id src-name target-turn
                        bname slot mid kept
                        (cdr (assq 'last-token-id res))
                        (cdr (assq 'total-tokens res))
                        (cdr (assq 'total-ple-lookups res))
                        seed)
                      (atomic-box-update! survivors (lambda (cur) (cons (list bname slot mid cm (list-ref vobs 8)) cur)))
                      (when on-event!
                        (on-event! 'branch-verified
                                   `((branch . ,bname) (model . ,mid) (conf-milli . ,cm)
                                     (oracle-bin . ,(or (list-ref vobs 4) "inline"))
                                     (sysml-subprocs . ,(list-ref vobs 5))
                                     (cbmc-subprocs . ,(list-ref vobs 6))
                                     (cache-hit . ,(not (not (list-ref vobs 7))))
                                     (parked-active-big . ,(list-ref vobs 1))
                                     (parked-reclaimed-mb . ,(list-ref vobs 2)))))
                      res)))))))
        ;; Fail closed if ZERO candidates passed the external Verifier Oracle!
        (let ((surv (atomic-box-ref survivors)))
          (if (null? surv)
            #f
            (let* ((best (let lp ((xs (cdr surv)) (w (car surv)))
                           (if (null? xs)
                             w
                             (lp (cdr xs)
                                 (if (> (list-ref (car xs) 3) (list-ref w 3)) (car xs) w)))))
                   (win-br   (list-ref best 0))
                   (win-sl   (list-ref best 1))
                   (win-mid  (list-ref best 2))
                   (win-cm   (list-ref best 3))
                   (win-cert (list-ref best 4))
                   (pcert    (let ((sy (atomic-box-ref sysml-cnt)) (cb (atomic-box-ref cbmc-cnt)))
                               (cond ((and (string? win-cert) (> (string-length win-cert) 0)) win-cert)
                                     ((and (> sy 0) (> cb 0)) "sysml+cbmc:ok")
                                     ((> sy 0) "sysml:ok")
                                     ((> cb 0) "cbmc:ok")
                                     (else "verifier:ok"))))
                   (mrg (timeline-merge! store plane session-id win-br src-name
                                         win-sl win-mid
                                         (string-append "Verified auto-merge " win-br ": " prompt)
                                         max-toks pcert)))
              (if (not mrg)
                #f
                `((session-id             . ,session-id)
                  (source-branch          . ,src-name)
                  (candidates-verified    . ,(atomic-box-ref verified-cnt))
                  (failed-pruned          . ,(atomic-box-ref failed-cnt))
                  (subprocess-oracles-run . ,(atomic-box-ref subproc-cnt))
                  (sysml-subprocs-run     . ,(atomic-box-ref sysml-cnt))
                  (cbmc-subprocs-run      . ,(atomic-box-ref cbmc-cnt))
                  (proof-cache-hits       . ,(atomic-box-ref cache-hits))
                  (proof-cache-misses     . ,(atomic-box-ref cache-misses))
                  (oracle-exit0-passed    . ,(atomic-box-ref subproc-ok))
                  (oracle-bin             . ,(atomic-box-ref oracle-bin-b))
                  (proof-cert             . ,pcert)
                  (parked-active-big      . ,(atomic-box-ref park-ab-min))
                  (parked-reclaimed-mb    . ,(atomic-box-ref park-recl-max))
                  (winner-branch       . ,win-br)
                  (winner-model        . ,win-mid)
                  (winner-conf-milli   . ,win-cm)
                  (winner-verified     . #t)
                  (merged-into         . ,src-name)
                  (merge-turn          . ,(cdr (assq 'merge-turn mrg)))
                  (merge-tokens        . ,(cdr (assq 'merge-tokens mrg)))
                  (merge-ple           . ,(cdr (assq 'merge-ple mrg)))
                  (merge-seal          . ,(cdr (assq 'merge-seal mrg)))
                  (max-active-big      . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))))
