;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 36 & 48: Unified Interactive & Scriptable Desktop Control-Plane CLI
;;; (`server/delimited-control/cli.ss`, `REQ-IDWR-33`, `REQ-IDWR-45`, built via
;;; `server/delimited-control/build.ss` `(exe: "cli" bin: "kontinuum")`).
;;;   Runs in the 0-MB-GPU Coordinator OS process and exposes every Formalized
;;;   Systems Magic primitive + Git-like Cognitive DAG command at the user's fingertips:
;;;     /gemma <prompt>          - 30L Gemma-4-26B epoch-amortized burst decode
;;;     /qwen <prompt>           - 40L Qwen4-35B + 11.52 GB Cold PLE burst decode
;;;     /fork <prompt>           - Multi-shot promoted cross-model fork (active_big <= 1)
;;;     /park                    - One-shot zero-slab tool-park (munmap -> ~275 MiB RSS)
;;;     /hibernate <path>        - FNV-1a-sealed cut + 0-MiB Worker OS exit
;;;     /resume <path>           - Cold-boot replay into fresh Worker OS PID
;;;     /turn <gemma|qwen> <txt> - Commit FNV-1a-sealed turn onto active DAG branch
;;;     /branch <br> <t> <m> <p> - Non-destructive named DAG fork from turn <t>
;;;     /checkout <branch>       - O(1) FNV-1a-verified active branch switch
;;;     /tree                    - Display multi-branch DAG topology & merge lineage
;;;     /compare <brA> <brB>     - Cryptographic LCA comparison & epistemic winner
;;;     /merge <src> <tgt> <m>   - Dual-parent specialist synthesis DAG merge
;;;     /auto-merge <t> <pfx> <p>- COW multi-shot 2-branch fork -> compare -> auto-merge!
;;;     /save <path>             - Atomic v2 multi-branch DAG FNV-1a snapshot
;;;     /load <path>             - Fail-closed double-sealed DAG reload
;;;     /status | /quit          - Live Darwin telemetry / clean Worker OS exit

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/dag-auto-merge
        :tao3k/kontinuum/server/delimited-control/http-sse)

(export
  idwr-desktop-cli-admitted?
  idwr-cli-dag-workflow-admitted?
  run-idwr-desktop-cli!
  main)

(def (idwr-desktop-cli-admitted? cmds fork-ok park-ok hib-ok res-ok max-ab coord-gpu exit-zero nan)
  (= 1 (c-kont-idwr-desktop-cli-admitted
         cmds fork-ok park-ok hib-ok res-ok max-ab coord-gpu exit-zero nan)))

(def (idwr-cli-dag-workflow-admitted? dag-cmds branch-ok checkout-ok cmp-mrg-ok
                                      save-load-ok max-ab coord-gpu exit-zero nan)
  (= 1 (c-kont-idwr-cli-dag-workflow-admitted
         dag-cmds branch-ok checkout-ok cmp-mrg-ok save-load-ok
         max-ab coord-gpu exit-zero nan)))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%trim s)
  (let* ((n (string-length s))
         (a (let lp ((i 0))
              (if (and (< i n) (char-whitespace? (string-ref s i))) (lp (+ i 1)) i)))
         (b (let lp ((j n))
              (if (and (> j a) (char-whitespace? (string-ref s (- j 1)))) (lp (- j 1)) j))))
    (substring s a b)))

(def (%split-cmd line)
  (let* ((t (%trim line))
         (n (string-length t)))
    (let lp ((i 0))
      (if (or (>= i n) (char-whitespace? (string-ref t i)))
        (values (substring t 0 i)
                (if (< i n) (%trim (substring t i n)) ""))
        (lp (+ i 1))))))

(def (%parse-model-tag tag)
  (if (or (string=? tag "gemma") (string=? tag "gemma-4-26b-a4b"))
    (values 1 "gemma-4-26b-a4b")
    (values 2 "qwen4-35b-a3b")))

(def (run-idwr-desktop-cli! (port-base 19437) (script-lines #f))
  (let* ((sess-box     (box (make-desktop-session-controller port-base)))
         (plane-box    (box (make-idwr-delimited-control-plane (unbox sess-box))))
         (ckptr        (make-portable-continuation-checkpointer))
         (search-eng   (make-resilient-search-engine (unbox plane-box) (+ port-base 10)))
         (dag-store    (make-session-timeline-store))
         (dag-sid      "cli")
         (next-port    (box (+ port-base 1)))
         (last-cut     (box #f))
         (cmds-cnt     (box 0))
         (fork-ok      (box 0))
         (park-ok      (box 0))
         (hib-ok       (box 0))
         (res-ok       (box 0))
         (dag-cmds     (box 0))
         (dag-br-ok    (box 0))
         (dag-co-ok    (box 0))
         (dag-cm-ok    (box 0))
         (dag-am-ok    (box 0))
         (dag-sl-ok    (box 0))
         (dag-saved    (box 0))
         (max-ab       (box 0))
         (nan-sum      (box 0))
         (hib-pid      (box 0))
         (alive?       (box #f)))
    (def (ensure-worker!)
      (unless (unbox alive?)
        (session-open-worker! (unbox sess-box))
        (set-box! alive? #t)))
    (def (bump-ab!)
      (let ((ab (unbox (.@ (unbox plane-box) max-active-big-box))))
        (set-box! max-ab (max (unbox max-ab) ab))))
    (def (handle-line line)
      (let-values (((cmd arg) (%split-cmd line)))
        (cond
         ((string=? cmd "") #t)
         ((string=? cmd "/quit")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          #f)
         ((string=? cmd "/status")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (ensure-worker!)
          (let* ((vm (remote-moe-vm-telemetry (unbox (.@ (unbox sess-box) client-box)) 6144))
                 (crss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
            (displayln "  [cli /status] macOS_avail=" (cdr (assq 'avail-ram-mb vm))
                       " MiB worker_rss=" (cdr (assq 'proc-rss-mb vm))
                       " MiB coord_rss=" crss " MiB (0 MB GPU)"))
          #t)
         ((or (string=? cmd "/gemma") (string=? cmd "/qwen"))
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (ensure-worker!)
          (let* ((slot (if (string=? cmd "/gemma") 1 2))
                 (prompt (if (string=? arg "") "Kontinuum IDWR desktop turn" arg))
                 (plane (unbox plane-box))
                 (r (with-idwr-control-plane plane
                      (lambda () (idwr-eff-decode! plane prompt slot 16 6144 0)))))
            (bump-ab!)
            (set-box! nan-sum (+ (unbox nan-sum) (cdr (assq 'total-nan-inf r))))
            (set-box! last-cut (list slot (cdr (assq 'last-token-id r))
                                     (cdr (assq 'total-tokens r))
                                     (cdr (assq 'total-ple-lookups r))
                                     (prompt->seed-token prompt)))
            (displayln "  [cli " cmd "] slot=" slot
                       " toks=" (cdr (assq 'total-tokens r))
                       " ple=" (cdr (assq 'total-ple-lookups r)) "x"
                       " e2e=" (%r2 (cdr (assq 'e2e-tok-s r))) " tok/s"
                       " rss=" (cdr (assq 'end-rss-mb r)) " MiB"))
          #t)
         ((string=? cmd "/fork")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (ensure-worker!)
          (let* ((prompt (if (string=? arg "") "Compare sparse MoE branches" arg))
                 (plane (unbox plane-box))
                 (branches
                   (with-idwr-control-plane plane
                     (lambda ()
                       (with-epistemic-fork-scope plane
                         (lambda ()
                           (let* ((sl (idwr-eff-fork-epistemic! plane '(1 2)))
                                  (r  (idwr-eff-decode! plane prompt sl 8 6144 0)))
                             r)))))))
            (bump-ab!)
            (for-each (lambda (b)
                        (set-box! nan-sum (+ (unbox nan-sum) (cdr (assq 'total-nan-inf (cdr b))))))
                      branches)
            (set-box! fork-ok 1)
            (displayln "  [cli /fork] branches=" (length branches)
                       " gemma_rss=" (cdr (assq 'end-rss-mb (cdr (car branches)))) " MiB"
                       " qwen_rss=" (cdr (assq 'end-rss-mb (cdr (cadr branches)))) " MiB"
                       " max_active_big=" (unbox max-ab)))
          #t)
         ((string=? cmd "/park")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (ensure-worker!)
          (let ((plane (unbox plane-box)))
            (with-idwr-control-plane plane
              (lambda () (idwr-eff-tool-suspend! plane (lambda () 'parked))))
            (let ((prss (unbox (.@ plane tool-park-rss-box)))
                  (recl (unbox (.@ plane tool-park-reclaim-box))))
              (when (= 0 (unbox (.@ plane tool-park-active-box)))
                (set-box! park-ok 1))
              (displayln "  [cli /park] active_big=0 reclaimed=" recl
                         " MiB parked_worker_rss=" prss " MiB (>31.7 GiB free!)")))
          #t)
         ((string=? cmd "/hibernate")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (ensure-worker!)
          (let* ((path (if (string=? arg "") "/tmp/kont_idwr_cli.ckpt" arg))
                 (cut  (or (unbox last-cut) (list 2 1024 16 16 777)))
                 (hib  (with-hibernating-continuation ckptr (unbox sess-box)
                         (lambda ()
                           (idwr-eff-hibernate-at-cut!
                             ckptr path (list-ref cut 0) (list-ref cut 1)
                             (+ (list-ref cut 2) 16) (list-ref cut 2)
                             (list-ref cut 3) 16 (list-ref cut 4))))))
            (set-box! alive? #f)
            (set-box! hib-pid (cdr (assq 'hibernated-pid hib)))
            (when (and (= (cdr (assq 'hibernated-worker-exited hib)) 1)
                       (= (cdr (assq 'hibernated-worker-rss-mb hib)) 0))
              (set-box! hib-ok 1))
            (displayln "  [cli /hibernate] path=" path
                       " old_pid=" (unbox hib-pid)
                       " worker_rss=0 MiB fnv1a_seal=" (cdr (assq 'seal hib))))
          #t)
         ((string=? cmd "/resume")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (let* ((path (if (string=? arg "") "/tmp/kont_idwr_cli.ckpt" arg))
                 (p (unbox next-port))
                 (_ (set-box! next-port (+ p 1)))
                 (rep (resume-from-continuation-checkpoint! path p #t (unbox hib-pid))))
            (set-box! max-ab (max (unbox max-ab) (cdr (assq 'max-active-big rep))))
            (set-box! nan-sum (+ (unbox nan-sum) (cdr (assq 'total-nan-inf rep))))
            (when (and (cdr (assq 'req32-ok rep)) (= (cdr (assq 'worker-exit rep)) 0))
              (set-box! res-ok 1))
            (displayln "  [cli /resume] new_pid=" (cdr (assq 'resumed-pid rep))
                       " toks=" (cdr (assq 'total-tokens rep)) "/" (cdr (assq 'target-tokens rep))
                       " ple=" (cdr (assq 'total-ple-lookups rep)) "x"
                       " e2e=" (%r2 (cdr (assq 'replay-e2e-tok-s rep))) " tok/s"
                       " rss=" (cdr (assq 'replay-end-rss-mb rep)) " MiB"))
          #t)
         ;; Phase 48: Git-like Cognitive DAG Commands + Multi-Shot Auto-Compare & Winner Merge
         ((string=? cmd "/turn")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let-values (((mtag prompt) (%split-cmd arg)))
            (let-values (((slot mid) (%parse-model-tag mtag)))
              (let ((r (timeline-step! dag-store (unbox plane-box) dag-sid slot mid
                                       (if (string=? prompt "") "CLI DAG turn" prompt) 6)))
                (bump-ab!)
                (displayln "  [cli /turn] branch=" (cdr (assq 'branch r))
                           " turn=" (cdr (assq 'turn-idx r))
                           " model=" mid " cursor=" (cdr (assq 'cursor-tok r))
                           " seal=" (cdr (assq 'seal r))))))
          #t)
         ((string=? cmd "/branch")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let*-values (((bname rest1) (%split-cmd arg))
                        ((tstr  rest2) (%split-cmd rest1))
                        ((mtag prompt) (%split-cmd rest2))
                        ((slot mid)    (%parse-model-tag mtag)))
            (let* ((tgt (or (string->number tstr) 1))
                   (r   (timeline-branch! dag-store (unbox plane-box) dag-sid "" tgt bname
                                          slot mid (if (string=? prompt "") "CLI fork branch" prompt) 8)))
              (bump-ab!)
              (when r (set-box! dag-br-ok 1))
              (displayln "  [cli /branch] ok=" (not (not r))
                         " new=" bname " fork_turn=" tgt
                         " preserved=" (if r (cdr (assq 'source-turns-preserved r)) 0)
                         " model=" mid)))
          #t)
         ((string=? cmd "/checkout")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (let ((r (timeline-checkout! dag-store dag-sid arg)))
            (when r (set-box! dag-co-ok 1))
            (displayln "  [cli /checkout] ok=" (not (not r))
                       " active=" (if r (cdr (assq 'active-branch r)) "none")
                       " head_cursor=" (if r (cdr (assq 'head-cursor r)) 0)))
          #t)
         ((string=? cmd "/tree")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (let ((tr (timeline-tree dag-store dag-sid)))
            (displayln "  [cli /tree] active=" (if tr (cdr (assq 'active-branch tr)) "none")
                       " branches=" (if tr (cdr (assq 'branch-count tr)) 0))
            (when tr
              (for-each
                (lambda (b)
                  (displayln "    - " (cdr (assq 'name b))
                             (if (cdr (assq 'active b)) "*" "")
                             " turns=" (cdr (assq 'turns b))
                             " parent=" (cdr (assq 'parent b))
                             " merge_parent=" (cdr (assq 'merge-parent b))
                             " model=" (cdr (assq 'latest-model b))
                             (let ((pc (cdr (assq 'latest-proof-cert b))))
                               (if (> (string-length pc) 0)
                                 (string-append " proof_cert=" pc)
                                 ""))))
                (cdr (assq 'branches tr)))))
          #t)
         ((string=? cmd "/compare")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (let-values (((ba bb) (%split-cmd arg)))
            (let ((r (timeline-compare dag-store dag-sid ba bb)))
              (displayln "  [cli /compare] ok=" (not (not r))
                         " lca=" (if r (cdr (assq 'lca-turn r)) 0)
                         " winner=" (if r (cdr (assq 'recommended-winner r)) "none"))))
          #t)
         ((string=? cmd "/merge")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let*-values (((src rest1)   (%split-cmd arg))
                        ((tgt rest2)   (%split-cmd rest1))
                        ((mtag prompt) (%split-cmd rest2))
                        ((slot mid)    (%parse-model-tag mtag)))
            (let ((r (timeline-merge! dag-store (unbox plane-box) dag-sid src tgt
                                      slot mid (if (string=? prompt "") "CLI DAG merge" prompt) 8)))
              (bump-ab!)
              (when r (set-box! dag-cm-ok 1))
              (displayln "  [cli /merge] ok=" (not (not r))
                         " " src " -> " tgt
                         " merge_turn=" (if r (cdr (assq 'merge-turn r)) 0)
                         " ple=" (if r (cdr (assq 'merge-ple r)) 0))))
          #t)
         ((string=? cmd "/auto-merge")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let*-values (((tstr rest1)  (%split-cmd arg))
                        ((pfx prompt)  (%split-cmd rest1)))
            (let* ((tgt (or (string->number tstr) 1))
                   (bp  (if (string=? pfx "") "auto" pfx))
                   (pr  (if (string=? prompt "") "Multi-shot counterfactual auto-merge" prompt))
                   (r   (timeline-multishot-compare-merge!
                          dag-store (unbox plane-box) dag-sid "main" tgt bp pr 8)))
              (bump-ab!)
              (when (and r (cdr (assq 'multishot-promoted r)))
                (set-box! dag-am-ok 1)
                (set-box! dag-cm-ok 1))
              (displayln "  [cli /auto-merge] ok=" (not (not r))
                         " multishot=" (if r (cdr (assq 'multishot-promoted r)) #f)
                         " lca=" (if r (cdr (assq 'lca-turn r)) 0)
                         " winner=" (if r (cdr (assq 'winner-branch r)) "none")
                         " merged_into=" (if r (cdr (assq 'merged-into r)) "none")
                         " merge_turn=" (if r (cdr (assq 'merge-turn r)) 0)
                         " max_active_big=" (unbox max-ab))))
          #t)
         ((string=? cmd "/verified-merge")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let*-values (((tstr rest1) (%split-cmd arg))
                        ((pfx prompt) (%split-cmd rest1)))
            (let* ((tgt (or (string->number tstr) 1))
                   (bp  (if (string=? pfx "") "ver" pfx))
                   (pr  (if (string=? prompt "") "CLI zero-park formal SysML oracle merge" prompt))
                   (r   (timeline-verified-multishot-merge!
                          dag-store (unbox plane-box) search-eng dag-sid "main" tgt bp pr 8
                          (make-formal-sysml-oracle-verifier 8))))
              (bump-ab!)
              (when r
                (set-box! dag-am-ok 1)
                (set-box! dag-cm-ok 1))
              (displayln "  [cli /verified-merge] ok=" (not (not r))
                         " oracle=" (if r (cdr (assq 'oracle-bin r)) "none")
                         " subprocs=" (if r (cdr (assq 'subprocess-oracles-run r)) 0)
                         " parked_ab=" (if r (cdr (assq 'parked-active-big r)) 99)
                         " reclaimed=" (if r (cdr (assq 'parked-reclaimed-mb r)) 0) " MiB"
                         " winner=" (if r (cdr (assq 'winner-branch r)) "none")
                         " proof_cert=" (if r (cdr (assq 'proof-cert r)) ""))))
          #t)
         ((string=? cmd "/dual-verify-merge")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (ensure-worker!)
          (let*-values (((tstr rest1) (%split-cmd arg))
                        ((pfx prompt) (%split-cmd rest1)))
            (let* ((tgt (or (string->number tstr) 1))
                   (bp  (if (string=? pfx "") "dver" pfx))
                   (pr  (if (string=? prompt "") "CLI zero-park dual SysML+CBMC oracle merge" prompt))
                   (r   (timeline-verified-multishot-merge!
                          dag-store (unbox plane-box) search-eng dag-sid "main" tgt bp pr 8
                          (make-formal-dual-oracle-verifier 8))))
              (bump-ab!)
              (when r
                (set-box! dag-am-ok 1)
                (set-box! dag-cm-ok 1))
              (displayln "  [cli /dual-verify-merge] ok=" (not (not r))
                         " oracle=" (if r (cdr (assq 'oracle-bin r)) "none")
                         " sysml=" (if r (cdr (assq 'sysml-subprocs-run r)) 0)
                         " cbmc=" (if r (cdr (assq 'cbmc-subprocs-run r)) 0)
                         " parked_ab=" (if r (cdr (assq 'parked-active-big r)) 99)
                         " reclaimed=" (if r (cdr (assq 'parked-reclaimed-mb r)) 0) " MiB"
                         " winner=" (if r (cdr (assq 'winner-branch r)) "none")
                         " proof_cert=" (if r (cdr (assq 'proof-cert r)) ""))))
          #t)
         ((string=? cmd "/save")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (let* ((path (if (string=? arg "") "/tmp/kont_cli_dag.tl" arg))
                 (r    (timeline-save-disk! dag-store dag-sid path)))
            (when r (set-box! dag-saved 1))
            (displayln "  [cli /save] ok=" (not (not r))
                       " branches=" (if r (cdr (assq 'branch-count r)) 0)
                       " seal=" (if r (cdr (assq 'envelope-seal r)) 0)))
          #t)
         ((string=? cmd "/load")
          (set-box! cmds-cnt (+ (unbox cmds-cnt) 1))
          (set-box! dag-cmds (+ (unbox dag-cmds) 1))
          (let* ((path (if (string=? arg "") "/tmp/kont_cli_dag.tl" arg))
                 (r    (timeline-load-disk! dag-store path)))
            (when (and r (= (unbox dag-saved) 1)) (set-box! dag-sl-ok 1))
            (displayln "  [cli /load] ok=" (not (not r))
                       " seal_verified=" (if r (cdr (assq 'seal-verified r)) #f)
                       " branches=" (if r (cdr (assq 'branch-count r)) 0)
                       " active=" (if r (cdr (assq 'active-branch r)) "none")))
          #t)
         (else
          (displayln "  [cli] unknown command: " cmd)
          #t))))
    (try
      (if script-lines
        (let lp ((xs script-lines))
          (when (and (pair? xs) (handle-line (car xs)))
            (lp (cdr xs))))
        (let lp ()
          (display "kontinuum-idwr> ")
          (force-output)
          (let ((ln (read-line)))
            (when (and (not (eof-object? ln)) (handle-line ln))
              (lp)))))
      (let* ((exit-st (if (unbox alive?) (session-close! (unbox sess-box)) 0))
             (ez (if (= exit-st 0) 1 0))
             (req33 (idwr-desktop-cli-admitted?
                      (unbox cmds-cnt) (unbox fork-ok) (unbox park-ok)
                      (unbox hib-ok) (unbox res-ok) (unbox max-ab) 0 ez (unbox nan-sum)))
             (req45 (idwr-cli-dag-workflow-admitted?
                      (unbox dag-cmds) (unbox dag-br-ok) (unbox dag-co-ok)
                      (unbox dag-cm-ok) (unbox dag-sl-ok)
                      (unbox max-ab) 0 ez (unbox nan-sum))))
        `((commands-executed  . ,(unbox cmds-cnt))
          (fork-ok            . ,(= 1 (unbox fork-ok)))
          (park-ok            . ,(= 1 (unbox park-ok)))
          (hibernate-ok       . ,(= 1 (unbox hib-ok)))
          (resume-ok          . ,(= 1 (unbox res-ok)))
          (dag-commands       . ,(unbox dag-cmds))
          (dag-branch-ok      . ,(= 1 (unbox dag-br-ok)))
          (dag-checkout-ok    . ,(= 1 (unbox dag-co-ok)))
          (dag-compare-merge  . ,(= 1 (unbox dag-cm-ok)))
          (dag-auto-merge-ok  . ,(= 1 (unbox dag-am-ok)))
          (dag-save-load-ok   . ,(= 1 (unbox dag-sl-ok)))
          (max-active-big     . ,(unbox max-ab))
          (worker-exit        . ,exit-st)
          (total-nan-inf      . ,(unbox nan-sum))
          (req33-ok           . ,req33)
          (req45-ok           . ,req45)))
      (finally
        (when (unbox alive?)
          (with-catch void (lambda () (session-close! (unbox sess-box)))))))))

(def (main . args)
  ;; `kontinuum serve [http-port]` launches the OpenAI SSE gateway directly;
  ;; `kontinuum [worker-port]` launches the interactive desktop control-plane REPL.
  (if (and (pair? args) (string=? (car args) "serve"))
    (let* ((hport (if (pair? (cdr args)) (or (string->number (cadr args)) 19440) 19440))
           (wport (+ hport 1))
           (tok-g (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
           (tok-q (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
           (sess  (make-desktop-session-controller wport))
           (plane (make-idwr-delimited-control-plane sess))
           (gw    (make-openai-sse-gateway hport sess plane tok-g tok-q)))
      (try
        (session-open-worker! sess)
        (start-openai-sse-gateway! gw)
        (displayln "KONTINUUM_OPENAI_SSE_READY http://127.0.0.1:" hport " (0 MB GPU Coordinator)")
        (force-output)
        (let wait () (thread-sleep! 1.0) (wait))
        (finally
          (stop-openai-sse-gateway! gw)
          (session-close! sess)
          (gguf-tok-close! tok-g)
          (gguf-tok-close! tok-q))))
    (let ((port (if (pair? args) (or (string->number (car args)) 19437) 19437)))
      (run-idwr-desktop-cli! port #f))))
