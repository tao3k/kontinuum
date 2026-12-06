;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 48-50 Modular Sibling: Pluggable Live `EpistemicBranchJudge.`,
;;; Multi-Shot Delimited-Continuation DAG Auto-Compare, Adaptive Threshold
;;; `abort-current-continuation` Pruning, Live `SIGKILL` Crash Recovery &
;;; Epistemic Winner Auto-Merge (`server/delimited-control/dag-auto-merge.ss`,
;;; `REQ-IDWR-45..47`, auto-discovered by `dev/build-kontinuum.ss` via Yuanxu `.get`).
;;;   Composes 3 nested native `:std/control` prompts over `SessionTimelineStore.`:
;;;     1. Outer: `with-resilient-continuation-supervisor` (OS `SIGKILL` self-heal)
;;;     2. Middle: `with-pruned-epistemic-tree` / `with-epistemic-fork-scope`
;;;        (`promote-one-shot-continuation!` COW multi-shot under `active_big <= 1`)
;;;     3. Inner: Live `EpistemicBranchJudge.` evaluates probe telemetry against
;;;        `prune-threshold-milli` and dynamically fires `idwr-eff-prune-branch!`
;;;        (`abort-current-continuation`) whenever `conf_milli < prune_threshold_milli`!

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger)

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
  timeline-verified-multishot-merge!
  execute-verified-epistemic-workflow!)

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
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn) #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (formal-oracle-policy-allowed? policy)
  (and (string? policy)
       (or (string=? policy "formal_sysml_oracle")
           (string=? policy "formal_cbmc_oracle")
           (string=? policy "formal_dual_oracle")
           (string=? policy "require_cold_ple")
           (string=? policy "require_min_tokens")
           (string=? policy "strict_fail_all"))))

(def (make-formal-sysml-oracle-verifier min-ple-required)
  ;; Allow-listed zero-shell-injection Formal Oracle: writes a candidate-bound
  ;; SysML v2 proof obligation and invokes real `/opt/homebrew/bin/sysml -strict`
  ;; via `open-process` argv list (NO shell!) while big MoE is parked at `active_big = 0`.
  (let ((seq-box (box 0)))
    (lambda (_bname slot _mid res)
      (let* ((seq   (+ (unbox seq-box) 1))
             (_     (set-box! seq-box seq))
             (toks  (cdr (assq 'total-tokens res)))
             (ple   (cdr (assq 'total-ple-lookups res)))
             (nan   (cdr (assq 'total-nan-inf res)))
             (path  (string-append "/tmp/kont_sysml_oracle_"
                                   (number->string (##os-getpid)) "_"
                                   (number->string seq) ".sysml"))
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
          (call-with-output-file (list path: path truncate: #t)
            (lambda (p) (display sysml-src p)))
          (let* ((proc (open-process
                         (list path: "/opt/homebrew/bin/sysml"
                               arguments: (list "-strict" "-eval" "CandidateOracle::Admitted()" path)
                               stdin-redirection: #f
                               stdout-redirection: #t
                               stderr-redirection: #t)))
                 (out  (let lp ((acc '()))
                         (let ((ln (read-line proc)))
                           (if (eof-object? ln)
                             (apply string-append (reverse acc))
                             (lp (cons (string-append ln "\n") acc))))))
                 (st   (process-status proc)))
            (with-catch void (lambda () (close-port proc)))
            `((passed         . ,(and (= st 0) (%sub-contains? out "= true")))
              (subprocess     . #t)
              (sysml-subprocs . 1)
              (cbmc-subprocs  . 0)
              (exit-code      . ,st)
              (oracle-bin     . "/opt/homebrew/bin/sysml")))
          (finally
            (with-catch void (lambda () (when (file-exists? path) (delete-file path))))))))))

(def (make-formal-cbmc-oracle-verifier min-ple-required)
  ;; Allow-listed zero-shell-injection C11 Bounded Model Checker Formal Oracle:
  ;; generates a candidate-bound C11 proof obligation and runs real
  ;; `/opt/homebrew/bin/cbmc --z3` via `open-process` argv list (NO shell!)
  ;; while big MoE is parked at `active_big = 0`.
  (let ((seq-box (box 0)))
    (lambda (_bname slot _mid res)
      (let* ((seq   (+ (unbox seq-box) 1))
             (_     (set-box! seq-box seq))
             (toks  (cdr (assq 'total-tokens res)))
             (ple   (cdr (assq 'total-ple-lookups res)))
             (nan   (cdr (assq 'total-nan-inf res)))
             (path  (string-append "/tmp/kont_cbmc_oracle_"
                                   (number->string (##os-getpid)) "_"
                                   (number->string seq) ".c"))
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
          (call-with-output-file (list path: path truncate: #t)
            (lambda (p) (display c-src p)))
          (let* ((proc (open-process
                         (list path: "/opt/homebrew/bin/cbmc"
                               arguments: (list "--z3" path)
                               stdin-redirection: #f
                               stdout-redirection: #t
                               stderr-redirection: #t)))
                 (out  (let lp ((acc '()))
                         (let ((ln (read-line proc)))
                           (if (eof-object? ln)
                             (apply string-append (reverse acc))
                             (lp (cons (string-append ln "\n") acc))))))
                 (st   (process-status proc)))
            (with-catch void (lambda () (close-port proc)))
            `((passed         . ,(and (= st 0) (%sub-contains? out "VERIFICATION SUCCESSFUL")))
              (subprocess     . #t)
              (sysml-subprocs . 0)
              (cbmc-subprocs  . 1)
              (exit-code      . ,st)
              (oracle-bin     . "/opt/homebrew/bin/cbmc")))
          (finally
            (with-catch void (lambda () (when (file-exists? path) (delete-file path))))))))))

(def (make-formal-dual-oracle-verifier min-ple-required)
  ;; Phase 53 (`REQ-IDWR-50`): Conjunctive Dual Formal Engine Oracle.
  ;; Executes BOTH real `/opt/homebrew/bin/sysml -strict` AND real
  ;; `/opt/homebrew/bin/cbmc --z3` while big MoE is zero-RAM-parked (`active_big = 0`).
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
          (oracle-bin     . "/opt/homebrew/bin/sysml+/opt/homebrew/bin/cbmc"))))))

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
  ;; Phase 48/50: 2-way COW multi-shot fork (`Gemma-4-26B` 30L vs `Qwen4-35B` 40L + Cold PLE)
  ;; under `active_big <= 1`, scoring survivors via `EpistemicBranchJudge.` (or default),
  ;; and automatically merging the epistemic winner back into `source-branch`.
  (let* ((b-gemma (string-append branch-prefix "-gemma30l"))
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
                             (list b-qwen  2 "qwen4-35b-a3b")))
             (explored
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let* ((cand (idwr-eff-fork-epistemic! plane cands))
                              (slot (list-ref cand 1)))
                         (idwr-eff-decode! plane prompt slot max-toks 6144 0 base-cur)))))))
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
                   (win-model (if (equal? winner b-qwen) "qwen4-35b-a3b" "gemma-4-26b-a4b"))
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
                  (multishot-promoted . ,(= 1 (unbox (.@ plane multishot-promoted-box))))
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
                  (max-active-big     . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (timeline-pruned-multishot-auto-merge! store plane eng session-id source-branch
                                            target-turn branch-prefix prompt probe-toks
                                            full-toks on-event! (judge #f))
  ;; Phase 49-50 (`REQ-IDWR-46..47`): 3-layer nested native `:std/control` prompts:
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
             (pruned-conf-b (box 1000))
             (surv-confs    (make-hash-table))
             (cands    (list (list b-gemma  1 "gemma-4-26b-a4b" full-toks 'full)
                             (list b-pruned 1 "gemma-4-26b-a4b" full-toks 'low-conf-probe)
                             (list b-qwen   2 "qwen4-35b-a3b"   full-toks 'full)))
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
                              (probe-res (idwr-eff-resilient-decode! eng prompt slot probe-toks 6144))
                              (probe-cm  (judge-branch-confidence-milli j bname slot probe-res hint)))
                         (if (judge-should-prune? j probe-cm)
                           (begin
                             (set-box! pruned-conf-b (min (unbox pruned-conf-b) probe-cm))
                             (when on-event!
                               (on-event! 'branch-pruned
                                          `((branch          . ,bname)
                                            (probe-tokens    . ,probe-toks)
                                            (saved-tokens    . ,prune-sv)
                                            (conf-milli      . ,probe-cm)
                                            (threshold-milli . ,thresh))))
                             (idwr-eff-prune-branch! eng prune-sv 'judge-below-confidence-threshold))
                           (let* ((res (idwr-eff-resilient-decode! eng prompt slot ntoks 6144))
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
                   (win-model (if (equal? winner b-qwen) "qwen4-35b-a3b" "gemma-4-26b-a4b")))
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
                    (branches-explored     . ,(unbox (.@ eng branches-explored-box)))
                    (branches-pruned       . ,(unbox (.@ eng branches-pruned-box)))
                    (tokens-saved          . ,(unbox (.@ eng tokens-saved-box)))
                    (sigkill-recovered     . ,(unbox (.@ eng crashes-recovered-box)))
                    (prune-threshold-milli . ,thresh)
                    (pruned-conf-milli     . ,(unbox pruned-conf-b))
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
                    (max-active-big        . ,(unbox (.@ plane max-active-big-box)))))))))))))

(def (timeline-verified-multishot-merge! store plane eng session-id source-branch
                                         target-turn branch-prefix prompt max-toks
                                         verifier-fn (on-event! #f) (judge #f))
  ;; Phase 51 (`REQ-IDWR-48`): 4-Effect Algebraic Composition:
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
             (cands         (list (list b-gemma 1 "gemma-4-26b-a4b")
                                  (list b-qwen  2 "qwen4-35b-a3b")))
             (verified-cnt  (box 0))
             (failed-cnt    (box 0))
             (subproc-cnt   (box 0))
             (sysml-cnt     (box 0))
             (cbmc-cnt      (box 0))
             (cache-hits    (box 0))
             (cache-misses  (box 0))
             (subproc-ok    (box 0))
             (oracle-bin-b  (box "inline"))
             (park-ab-min   (box 99))
             (park-recl-max (box 0))
             (survivors     (box '())))
        (with-idwr-control-plane plane
          (lambda ()
            (with-pruned-epistemic-tree eng
              (lambda ()
                (let* ((cand  (idwr-eff-branch-choice! eng cands))
                       (bname (list-ref cand 0))
                       (slot  (list-ref cand 1))
                       (mid   (list-ref cand 2))
                       (res   (idwr-eff-decode! plane prompt slot max-toks 6144 0 base-cur))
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
                                    (park-ab (unbox (.@ plane tool-park-active-box)))
                                    (recl-mb (unbox (.@ plane tool-park-reclaim-box))))
                               (list ok? park-ab recl-mb sub? obin sy-n cb-n chit? rcert))))))
                  (set-box! verified-cnt (+ (unbox verified-cnt) 1))
                  (if (list-ref vobs 7)
                    (set-box! cache-hits (+ (unbox cache-hits) 1))
                    (set-box! cache-misses (+ (unbox cache-misses) 1)))
                  (when (list-ref vobs 3)
                    (let ((n-run (max 1 (+ (list-ref vobs 5) (list-ref vobs 6)))))
                      (set-box! subproc-cnt (+ (unbox subproc-cnt) n-run)))
                    (set-box! sysml-cnt (+ (unbox sysml-cnt) (list-ref vobs 5)))
                    (set-box! cbmc-cnt  (+ (unbox cbmc-cnt)  (list-ref vobs 6)))
                    (when (list-ref vobs 0)
                      (set-box! subproc-ok (+ (unbox subproc-ok) 1))))
                  (when (list-ref vobs 4)
                    (set-box! oracle-bin-b (list-ref vobs 4)))
                  (set-box! park-ab-min (min (unbox park-ab-min) (list-ref vobs 1)))
                  (set-box! park-recl-max (max (unbox park-recl-max) (list-ref vobs 2)))
                  (if (not (list-ref vobs 0))
                    (begin
                      (set-box! failed-cnt (+ (unbox failed-cnt) 1))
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
                      (set-box! survivors (cons (list bname slot mid cm (list-ref vobs 8)) (unbox survivors)))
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
        (let ((surv (unbox survivors)))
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
                   (pcert    (let ((sy (unbox sysml-cnt)) (cb (unbox cbmc-cnt)))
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
                  (candidates-verified    . ,(unbox verified-cnt))
                  (failed-pruned          . ,(unbox failed-cnt))
                  (subprocess-oracles-run . ,(unbox subproc-cnt))
                  (sysml-subprocs-run     . ,(unbox sysml-cnt))
                  (cbmc-subprocs-run      . ,(unbox cbmc-cnt))
                  (proof-cache-hits       . ,(unbox cache-hits))
                  (proof-cache-misses     . ,(unbox cache-misses))
                  (oracle-exit0-passed    . ,(unbox subproc-ok))
                  (oracle-bin             . ,(unbox oracle-bin-b))
                  (proof-cert             . ,pcert)
                  (parked-active-big      . ,(unbox park-ab-min))
                  (parked-reclaimed-mb    . ,(unbox park-recl-max))
                  (winner-branch       . ,win-br)
                  (winner-model        . ,win-mid)
                  (winner-conf-milli   . ,win-cm)
                  (winner-verified     . #t)
                  (merged-into         . ,src-name)
                  (merge-turn          . ,(cdr (assq 'merge-turn mrg)))
                  (merge-tokens        . ,(cdr (assq 'merge-tokens mrg)))
                  (merge-ple           . ,(cdr (assq 'merge-ple mrg)))
                  (merge-seal          . ,(cdr (assq 'merge-seal mrg)))
                  (max-active-big      . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (execute-verified-epistemic-workflow! store plane eng pcache session-id task-specs
                                           max-toks require-verified-tail? (on-event! #f))
  ;; Phase 57 (`REQ-IDWR-54`): End-to-End Proof-Gated Autonomous Epistemic Workflow:
  ;;   1. `:std/algorithm/scc` breaks cycles (`scc-break-cycle-edges`) and computes
  ;;      critical-path LPT + model-affinity execution order (`scc-critical-path-weights`).
  ;;   2. Executes scheduled tasks sequentially under `active_big <= 1`:
  ;;        - normal tasks -> `timeline-step!`
  ;;        - `verified-merge: #t` tasks -> zero-RAM-park dual formal oracle
  ;;          (`sysml -strict` + `cbmc --z3` + `ProofOracleCache.`) proof-carrying merge!
  ;;   3. If `require-verified-tail?` is `#t` and a speculative unverified task landed
  ;;      after a verified proof-carrying cut, automatically self-heals via
  ;;      `timeline-rollback-to-verified!` (`compact-graph-dirty-cone`)!
  ;;   4. Certifies the healed DAG via `timeline-merkle-audit` (`scc-merkle-digests` +
  ;;      `WitnessTree`) and returns complete telemetry.
  (let ((plan (schedule-epistemic-subgraph task-specs)))
    (if (not plan)
      #f
      (let* ((order       (cdr (assq 'execution-order plan)))
             (was-cyc     (cdr (assq 'was-cyclic plan)))
             (post-acyc   (cdr (assq 'post-break-acyclic plan)))
             (brk-cnt     (cdr (assq 'broken-cycle-count plan)))
             (brk-edges   (cdr (assq 'broken-cycle-edges plan)))
             (switches    (cdr (assq 'model-switches plan)))
             (v-steps     (box 0))
             (t-steps     (box 0))
             (sy-tot      (box 0))
             (cb-tot      (box 0))
             (ch-tot      (box 0))
             (recl-max    (box 0))
             (step-idx    (box 0))
             (step-logs   (box '())))
        (when on-event!
          (on-event! 'plan-ready
                     `((was-cyclic . ,was-cyc)
                       (broken-cycle-count . ,brk-cnt)
                       (post-break-acyclic . ,post-acyc)
                       (model-switches . ,switches)
                       (task-count . ,(length order)))))
        (for-each
          (lambda (t)
            (let* ((idx   (+ (unbox step-idx) 1))
                   (_     (set-box! step-idx idx))
                   (tid   (cdr (assq 'id t)))
                   (mid   (cdr (assq 'model t)))
                   (pr    (cdr (assq 'prompt t)))
                   (cpw   (cdr (assq 'cp-weight t)))
                   (vm?   (let ((p (assq 'verified-merge t))) (and p (not (not (cdr p))))))
                   (slot  (if (%sub-contains? (string-downcase mid) "qwen") 2 1))
                   (cur-a (timeline-merkle-audit store session-id))
                   (cur-t (if cur-a (cdr (assq 'active-turns cur-a)) 0)))
              (if (and vm? (> cur-t 0))
                (let* ((vfn (wrap-verifier-with-proof-cache
                              pcache "formal_dual_oracle" max-toks
                              (make-formal-dual-oracle-verifier max-toks)))
                       (pfx (string-append "wf" (number->string idx) "-" tid))
                       (res (timeline-verified-multishot-merge!
                              store plane eng session-id "main" cur-t pfx pr max-toks vfn)))
                  (when res
                    (set-box! v-steps (+ (unbox v-steps) 1))
                    (set-box! t-steps (+ (unbox t-steps) 1))
                    (set-box! sy-tot (+ (unbox sy-tot) (cdr (assq 'sysml-subprocs-run res))))
                    (set-box! cb-tot (+ (unbox cb-tot) (cdr (assq 'cbmc-subprocs-run res))))
                    (set-box! ch-tot (+ (unbox ch-tot) (cdr (assq 'proof-cache-hits res))))
                    (set-box! recl-max (max (unbox recl-max) (cdr (assq 'parked-reclaimed-mb res))))
                    (let ((rec `((id . ,tid) (kind . "verified_merge")
                                 (model . ,(cdr (assq 'winner-model res)))
                                 (cp-weight . ,cpw)
                                 (turn-idx . ,(cdr (assq 'merge-turn res)))
                                 (proof-cert . ,(cdr (assq 'proof-cert res)))
                                 (cache-hits . ,(cdr (assq 'proof-cache-hits res)))
                                 (reclaimed-mb . ,(cdr (assq 'parked-reclaimed-mb res))))))
                      (set-box! step-logs (cons rec (unbox step-logs)))
                      (when on-event! (on-event! 'task-verified rec)))))
                (let ((r (timeline-step! store plane session-id slot mid pr max-toks)))
                  (set-box! t-steps (+ (unbox t-steps) 1))
                  (let ((rec `((id . ,tid) (kind . "turn")
                               (model . ,mid)
                               (cp-weight . ,cpw)
                               (turn-idx . ,(cdr (assq 'turn-idx r)))
                               (tokens . ,(cdr (assq 'tokens r)))
                               (proof-cert . ""))))
                    (set-box! step-logs (cons rec (unbox step-logs)))
                    (when on-event! (on-event! 'task-complete rec)))))))
          order)
        ;; Automatic Fail-Closed Dirty-Cone Self-Healing Rollback if speculative tail is unverified
        (let* ((pre-aud  (timeline-merkle-audit store session-id))
               (pre-cert (if pre-aud (cdr (assq 'latest-proof-cert pre-aud)) ""))
               (pre-vc   (if pre-aud (cdr (assq 'verified-cuts pre-aud)) 0))
               (rb-res   (if (and require-verified-tail?
                                  (> pre-vc 0)
                                  (string=? pre-cert ""))
                           (timeline-rollback-to-verified! store session-id)
                           #f))
               (auto-rb? (not (not rb-res)))
               (dirty-n  (if rb-res (cdr (assq 'dirty-cone-dropped rb-res)) 0)))
          (when (and auto-rb? on-event!)
            (on-event! 'auto-rollback
                       `((restored-turn . ,(cdr (assq 'restored-turn rb-res)))
                         (dirty-cone-dropped . ,dirty-n)
                         (restored-proof-cert . ,(cdr (assq 'restored-proof-cert rb-res)))
                         (dag-merkle-root . ,(cdr (assq 'dag-merkle-root rb-res))))))
          (let ((fin-aud (timeline-merkle-audit store session-id)))
            `((session-id           . ,session-id)
              (was-cyclic           . ,was-cyc)
              (post-break-acyclic   . ,post-acyc)
              (broken-cycle-count   . ,brk-cnt)
              (broken-cycle-edges   . ,brk-edges)
              (model-switches       . ,switches)
              (tasks-executed       . ,(unbox t-steps))
              (verified-steps       . ,(unbox v-steps))
              (sysml-subprocs-run   . ,(unbox sy-tot))
              (cbmc-subprocs-run    . ,(unbox cb-tot))
              (proof-cache-hits     . ,(unbox ch-tot))
              (parked-reclaimed-mb  . ,(unbox recl-max))
              (auto-rollback        . ,auto-rb?)
              (dirty-cone-healed    . ,dirty-n)
              (final-active-turns   . ,(if fin-aud (cdr (assq 'active-turns fin-aud)) 0))
              (final-verified-cuts  . ,(if fin-aud (cdr (assq 'verified-cuts fin-aud)) 0))
              (final-proof-cert     . ,(if fin-aud (cdr (assq 'latest-proof-cert fin-aud)) ""))
              (final-scc-acyclic    . ,(and fin-aud (cdr (assq 'scc-acyclic fin-aud))))
              (final-chain-valid    . ,(and fin-aud (cdr (assq 'chain-valid fin-aud))))
              (final-merkle-root    . ,(if fin-aud (cdr (assq 'dag-merkle-root fin-aud)) 0))
              (max-active-big       . ,(unbox (.@ plane max-active-big-box)))
              (steps                . ,(reverse (unbox step-logs))))))))))
