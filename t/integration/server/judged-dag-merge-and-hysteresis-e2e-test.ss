;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 65 End-to-End Integration Suite (`judged-dag-merge-and-hysteresis-e2e-test.ss`):
;;;   1. Materialized merge-head session continuation (`materialize?: #t`): copies `1..lca`,
;;;      chains Turn `lca + 1`, supports subsequent `.record-turn!`, `.rewind!`, `.fork-branch!`,
;;;      recursive 2nd-generation DAG merge, double-sealed disk reload, and `409` non-destructive
;;;      denial if `target-sid` already exists.
;;;   2. Policy-blind SRFI-226 `'dag/verify-branch` + `'dag/judge-merge-winner` effects:
;;;      - Both fail verifier -> fail-closed `422 all-branches-failed-verification`
;;;      - One fails with `require-both-verified?: #t` -> `422 branch-failed-verification`
;;;      - One fails with `require-both-verified?: #f` -> verified survivor wins & prunes failed cursor
;;;      - Both pass but `max(score) < prune-threshold-milli` -> 1-shot `abort-effect-k!`
;;;        (`'pruned-low-confidence`) with ZERO timeline mutation!
;;;      - Equal scores `>= thresh` -> deterministic `'left` tie-break; right > left -> `'right`
;;;        with live C4 diamond LoRA dedup (`a+b` U `b+c` -> `a+b+c`) + materialized head!
;;;   3. Live HTTP/1.1 `POST /v1/timelines/merge` with `"materialize": true` followed immediately
;;;      by `POST /v1/timelines/record` continuing on the merged session head.
;;;   4. Live 5-stage SSE-guarded OOPP wave running `'emmu/migrate-block-tiers` (ADR-0104
;;;      `decide-emmu-block-tier-migration` + real C11 Seqlock `migrate-emmu-block-tier!`):
;;;      - Enforces deadband anti-thrash NOOP, cooldown NOOP, RT-1 sink/local anchor immunity,
;;;        `max-hot-interior` budget cap (`<= 1`), and real C11 Seqlock `+4` commit (`seq: 8 -> 12 -> 16`)!

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/encoding/json
        :std/os/pid
        :clan/poo/object
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/timeline-binding
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        :std/sync/atomic)

(export judged-dag-merge-and-hysteresis-e2e-test)

(def %jopts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
(def (%jenc obj) (let ((sp (open-output-string))) (write-json sp obj) (get-output-string sp)))
(def (%jdec s) (read-json (open-input-string s) %jopts))

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-f32-range n seed lo hi)
  (let ((v (make-f32vector n 0.0)) (span (- hi lo)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (/ (exact->inexact (modulo nx 10001)) 10000.0)))
          (f32vector-set! v i (+ lo (* u span)))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-q4k M K seed)
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* M nb 144) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-q6k V K seed)
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* V nb 210) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy src)
  (let* ((n (f32vector-length src)) (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! dst i (f32vector-ref src i)) (lp (fx+ i 1))))
    dst))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (nm) (with-catch void (lambda () (delete-file (path-expand nm dir)))))
              (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%write-peft! dir rank din dout av bv)
  (write-peft-adapter-package!
    dir
    (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                ("dtype" "F32") ("rank" rank) ("d_in" din) ("d_out" dout)
                ("a_f32" av) ("b_f32" bv)))
    default-rank: rank default-alpha: (exact->inexact rank)
    target-modules: '("o_proj")))

(def (%http-json port method path obj)
  (let* ((body (if obj (%jenc obj) ""))
         (bb   (string->bytes body))
         (req  (string->bytes
                 (string-append method " " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                                "Content-Type: application/json\r\n"
                                "Content-Length: " (number->string (u8vector-length bb)) "\r\n"
                                "Connection: close\r\n\r\n")))
         (cli  (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (write-subu8vector req 0 (u8vector-length req) cli)
        (when (> (u8vector-length bb) 0) (write-subu8vector bb 0 (u8vector-length bb) cli))
        (force-output cli)
        (let ((chunks '()))
          (let lp ()
            (let* ((buf (make-u8vector 4096 0)) (got (read-subu8vector buf 0 4096 cli)))
              (when (and (integer? got) (> got 0))
                (set! chunks (cons (subu8vector buf 0 got) chunks)) (lp))))
          (let* ((ord (reverse chunks))
                 (tot (apply + (map u8vector-length ord)))
                 (all (make-u8vector tot 0)))
            (let cp ((xs ord) (off 0))
              (when (pair? xs)
                (let* ((c (car xs)) (cn (u8vector-length c)))
                  (let ilp ((i 0))
                    (when (fx< i cn)
                      (u8vector-set! all (fx+ off i) (u8vector-ref c i)) (ilp (fx+ i 1))))
                  (cp (cdr xs) (fx+ off cn)))))
            (let* ((sep (let slp ((i 0))
                          (cond ((fx> (fx+ i 4) tot) #f)
                                ((and (fx= (u8vector-ref all i) 13)
                                      (fx= (u8vector-ref all (fx+ i 1)) 10)
                                      (fx= (u8vector-ref all (fx+ i 2)) 13)
                                      (fx= (u8vector-ref all (fx+ i 3)) 10)) i)
                                (else (slp (fx+ i 1))))))
                   (hstr (bytes->string (subu8vector all 0 (or sep tot))))
                   (bstr (if sep (bytes->string (subu8vector all (fx+ sep 4) tot)) ""))
                   (sp1  (let flp ((i 0))
                           (cond ((fx>= i (string-length hstr)) 0)
                                 ((char=? (string-ref hstr i) #\space) (fx+ i 1))
                                 (else (flp (fx+ i 1))))))
                   (code (string->number (substring hstr sp1 (+ sp1 3)))))
              (values code (if (> (string-length bstr) 0) (%jdec bstr) #f))))))
      (with-catch void (lambda () (close-port cli))))))

(def judged-dag-merge-and-hysteresis-e2e-test
  (test-suite "Phase 65: Materialized DAG Merge, SRFI-226 Judge Effects & Hysteresis Block Migration"

    (test-case "1. Materialized merge-head continuation, recursive 2nd-gen merge & disk reload"
      (let* ((tmp  (%make-tmp-dir "kont-p65-mat"))
             (da   (path-expand "a" tmp)) (db (path-expand "b" tmp))
             (dc   (path-expand "c" tmp)) (dd (path-expand "d" tmp))
             (snap (path-expand "mat.json" tmp))
             (cp   (make-delta-strata-control-plane 20000 #t))
             (tl   (make-policy-bound-timeline))
             (tl2  (make-policy-bound-timeline)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (%write-peft! da 2 16 16 (%synth-f32 32 901 0.05) (%synth-f32 32 907 0.05))
            (%write-peft! db 2 16 16 (%synth-f32 32 911 0.05) (%synth-f32 32 919 0.05))
            (%write-peft! dc 2 16 16 (%synth-f32 32 929 0.05) (%synth-f32 32 937 0.05))
            (%write-peft! dd 2 16 16 (%synth-f32 32 941 0.05) (%synth-f32 32 947 0.05))
            (.call cp .load-package! da 'a 10) (.call cp .load-package! db 'b 10)
            (.call cp .load-package! dc 'c 10) (.call cp .load-package! dd 'd 10)
            ;; 2-turn shared trunk -> fork L, R, and Z
            (.call tl .record-turn! "root" 10 "qwen4:b" 10 cp)
            (.call tl .record-turn! "root" 20 "qwen4:b" 10 cp)
            (.call tl .fork-branch! "root" 2 "L" 10)
            (.call tl .fork-branch! "root" 2 "R" 10)
            (.call tl .fork-branch! "root" 2 "Z" 10)
            (.call tl .record-turn! "L" 31 "qwen4:a+b" 10 cp)
            (.call tl .record-turn! "R" 32 "qwen4:b+c" 10 cp)
            (.call tl .record-turn! "Z" 33 "qwen4:c+d" 10 cp)
            ;; Reject materializing onto existing session (409 non-destructive!)
            (let-values (((ox cx rx) (.call tl .merge-branches! "root" "L" "R" 10 cp materialize?: #t)))
              (check ox => #f) (check cx => 409) (check rx => 'target-session-already-exists))
            ;; Materialize gen-1 merge head `M1`: copies LCA prefix 1..2 + chains Turn 3 (`qwen4:a+b+c`)
            (let-values (((om cm mn) (.call tl .merge-branches! "M1" "L" "R" 10 cp
                                            winner-cursor: 32 materialize?: #t)))
              (check om => #t) (check cm => 200)
              (check (hash-get mn "materialized") => #t)
              (check (hash-get mn "lca_turn") => 2)
              (check (hash-get mn "materialized_turn") => 3)
              (check (length (.call tl .session-history "M1")) => 3))
            ;; Continue recording Turn 4 directly on `M1` & verify rewind back to Turn 3!
            (let-values (((ot ct et) (.call tl .record-turn! "M1" 44 "qwen4:a+b+c" 10 cp)))
              (check ot => #t) (check ct => 200) (check (hash-get et "turn_idx") => 4))
            (let-values (((orw crw rrw) (.call tl .rewind! "M1" 3 10 cp)))
              (check orw => #t) (check crw => 200)
              (check (hash-get rrw "cursor_tok") => 32))
            ;; Recursive 2nd-generation DAG merge `merge(M1, Z) -> M2` (`a+b+c` U `c+d` -> `a+b+c+d`)!
            (let-values (((om2 cm2 mn2) (.call tl .merge-branches! "M2" "M1" "Z" 10 cp
                                              winner-cursor: 33 materialize?: #t)))
              (check om2 => #t) (check cm2 => 200)
              (check (hash-get mn2 "lca_turn") => 2)
              (check (hash-get mn2 "dedup_count") => 1)
              (check (hash-get mn2 "merged_model_spec") => "qwen4:a+b+c+d")
              (check (length (.call tl .session-history "M2")) => 3))
            ;; Full double-sealed persistence round-trip validates materialized chains!
            (.call tl .save-disk! snap)
            (let-values (((ol cl rl) (.call tl2 .load-disk! snap)))
              (check ol => #t) (check cl => 200)
              (check (hash-get rl "merge_nodes") => 2)
              (check (length (.call tl2 .session-history "M2")) => 3)))
          (begin (%rm-rf-dir da) (%rm-rf-dir db) (%rm-rf-dir dc) (%rm-rf-dir dd)
                 (%rm-rf-dir tmp)))))

    (test-case "2. SRFI-226 'dag/verify-branch + 'dag/judge-merge-winner (all-fail, abort, tie-break & merge)"
      (let* ((cp (make-delta-strata-control-plane 10000 #t))
             (tl (make-policy-bound-timeline))
             (ver-b (make-atomic-box 0)) (prn-b (make-atomic-box 0)) (ab-b (make-atomic-box 0)))
        (.call tl .record-turn! "t" 10 "gemma4" 7 cp)
        (.call tl .fork-branch! "t" 1 "bL" 7)
        (.call tl .fork-branch! "t" 1 "bR" 7)
        (.call tl .record-turn! "bL" 111 "gemma4" 7 cp)
        (.call tl .record-turn! "bR" 222 "gemma4" 7 cp)
        ;; (a) Both fail verifier -> fail-closed 422, zero merge recorded!
        (let ((r1 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (_b _c _m) #f)
                            verified-box: ver-b pruned-box: prn-b)
                          (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
                    (lambda () (execute-judged-dag-merge! tl cp "m-none" "bL" "bR" 7)))))
          (check (hash-get r1 "ok") => #f)
          (check (hash-get r1 "code") => 422)
          (check (hash-get r1 "status") => 'all-branches-failed-verification)
          (check (atomic-box-ref prn-b) => 2)
          (check (length (hash-get (.call tl .summary) "merge_nodes")) => 0))
        ;; (b) Single verifier failure + require-both-verified?: #t -> 422
        (let ((r2 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (b _c _m) (equal? b "bL")))
                          (make-epistemic-merge-judge-handler (lambda (_b _c _m) 900) 650))
                    (lambda () (execute-judged-dag-merge! tl cp "m-strict" "bL" "bR" 7
                                                          require-both-verified?: #t)))))
          (check (hash-get r2 "code") => 422)
          (check (hash-get r2 "status") => 'branch-failed-verification))
        ;; (c) Both pass verifier, scores < prune-threshold (650) -> 1-shot abort-effect-k!, 0 mutation!
        (let ((r3 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (_b _c _m) #t))
                          (make-epistemic-merge-judge-handler
                            (lambda (b _c _m) (if (equal? b "bL") 420 510))
                            650 pruned-abort-box: ab-b))
                    (lambda () (execute-judged-dag-merge! tl cp "m-low" "bL" "bR" 7)))))
          (check (hash-get r3 "ok") => #f)
          (check (hash-get r3 "status") => 'pruned-low-confidence)
          (check (atomic-box-ref ab-b) => 1)
          (check (null? (.call tl .session-history "m-low")) => #t)
          (check (length (hash-get (.call tl .summary) "merge_nodes")) => 0))
        ;; (d) Equal verified scores (780 == 780 >= 650) -> deterministic 'left tie-break!
        (let ((r4 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (_b _c _m) #t))
                          (make-epistemic-merge-judge-handler (lambda (_b _c _m) 780) 650))
                    (lambda () (execute-judged-dag-merge! tl cp "m-tie" "bL" "bR" 7)))))
          (check (hash-get r4 "ok") => #t)
          (check (hash-get r4 "winner_side") => 'left)
          (check (hash-get (hash-get r4 "merge_node") "winner_cursor") => 111)
          (check (length (.call tl .session-history "m-tie")) => 2))
        ;; (e) Right score higher (910 > 720) -> 'right wins & materializes cursor 222!
        (let ((r5 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (_b _c _m) #t))
                          (make-epistemic-merge-judge-handler
                            (lambda (b _c _m) (if (equal? b "bR") 910 720)) 650))
                    (lambda () (execute-judged-dag-merge! tl cp "m-right" "bL" "bR" 7)))))
          (check (hash-get r5 "ok") => #t)
          (check (hash-get r5 "winner_side") => 'right)
          (check (hash-get (hash-get r5 "merge_node") "winner_cursor") => 222))
        ;; (f) Single verified survivor (`bR` passes, `bL` fails, `require-both-verified?: #f`)
        (let ((r6 (with-oopp-effect-policy
                    (list (make-branch-verifier-handler (lambda (b _c _m) (equal? b "bR")))
                          (make-epistemic-merge-judge-handler (lambda (_b _c _m) 0) 999))
                    (lambda () (execute-judged-dag-merge! tl cp "m-surv" "bL" "bR" 7)))))
          (check (hash-get r6 "ok") => #t)
          (check (hash-get r6 "winner_branch") => "bR"))))

    (test-case "3. Live HTTP POST /v1/timelines/merge with materialize=true + immediate /record continuation"
      (let* ((cp  (make-delta-strata-control-plane 10000 #t))
             (tl  (make-policy-bound-timeline))
             (srv (start-delta-strata-loopback-server!
                    cp 0
                    extra-router: (lambda (m p b) (dispatch-policy-timeline-route tl cp m p b))))
             (port (vector-ref srv 1)))
        (unwind-protect
          (begin
            (%http-json port "POST" "/v1/timelines/record"
              (hash ("session_id" "h0") ("cursor_tok" 5) ("model" "qwen4") ("domain_tag" 3)))
            (%http-json port "POST" "/v1/timelines/fork"
              (hash ("src_session" "h0") ("at_turn" 1) ("dst_session" "hL") ("domain_tag" 3)))
            (%http-json port "POST" "/v1/timelines/fork"
              (hash ("src_session" "h0") ("at_turn" 1) ("dst_session" "hR") ("domain_tag" 3)))
            (let-values (((cm jm) (%http-json port "POST" "/v1/timelines/merge"
                                    (hash ("target_session" "hM") ("left_session" "hL")
                                          ("right_session" "hR") ("domain_tag" 3)
                                          ("winner_cursor" 77) ("materialize" #t)))))
              (check cm => 200)
              (check (hash-get jm "materialized") => #t)
              (check (hash-get jm "materialized_turn") => 2))
            (let-values (((cr jr) (%http-json port "POST" "/v1/timelines/record"
                                    (hash ("session_id" "hM") ("cursor_tok" 88)
                                          ("model" "qwen4") ("domain_tag" 3)))))
              (check cr => 200)
              (check (hash-get jr "turn_idx") => 3)))
          (stop-delta-strata-loopback-server! srv))))

    (test-case "4. Live 5-stage OOPP wave with 'emmu/migrate-block-tiers hysteresis & real C11 Seqlock"
      (let* ((pool (create-worker-slab-pool 9))
             (mode (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0 (%synth-f32 (* nh dk dv) 953 0.1))
             (g-q  (%synth-f32 (* nh T dk) 967 0.2))
             (g-k  (%synth-f32 (* nh T dk) 971 0.2))
             (g-v  (%synth-f32 (* nh T dv) 977 0.2))
             (g-a  (%synth-f32-range (* nh T) 983 0.75 0.92))
             (g-b  (%synth-f32-range (* nh T) 991 0.08 0.20))
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (kv-sz (* nkv nb bt hd))
             (a-q   (make-f32vector (* B H) 0.2))
             (a-k32 (%synth-f32 kv-sz 997 0.25))
             (a-v32 (%synth-f32 kv-sz 1009 0.20))
             (kmin  (make-u16vector (* nkv nb hd) (flonum->f16-bits -0.05)))
             (kmax  (make-u16vector (* nkv nb hd) (flonum->f16-bits 0.05)))
             (bdom  (make-u32vector (* nkv nb) 42))
             (bseq  (make-u32vector (* nkv nb) 4))
             (btier0 (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 1 14 15))
             (a-vis (make-u8vector (* B nk) 1))
             (M-ffn 64) (V 512) (C 16)
             (f-x   (%synth-f32 (* B H) 1013 0.3))
             (f-w   (%synth-q4k M-ffn H 1019))
             (v-x   (%synth-f32 (* B H) 1021 0.5))
             (v-wn  (%synth-f32 H 1031 0.8))
             (v-w   (%synth-q6k V H 1033))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (reg   (make-delta-stratum-registry 20000 #t))
             ;; Strict hysteresis policy: promote>=1500, demote<=300, cooldown=2, max_hot_interior=1!
             (hpol  (compile-emmu-tier-hysteresis-policy 1500 300 2 1))
             (gov   (make-emmu-slab-demotion-governor nkv nb bt hd a-k32 a-v32
                      n-sink: 2 n-local: 2
                      k-min-u16: kmin k-max-u16: kmax
                      blk-dom-u32: bdom blk-seq-u32: bseq)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx* i 23)) (lp (fx+ i 1))))
        (let ((run-mig
                (lambda (ep probes)
                  (let ((cfg (hash ("slab_pool" pool) ("domain_tag" 42)
                                   ("kv_backend_select?" #t) ("host_pressure" 3)
                                   ("kv_slab_governor" gov) ("wave_epoch" ep)
                                   ("block_migration_probes" probes)
                                   ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
                                   ("gdn_s" (%f32-copy g-s0)) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                                   ("gdn_alpha" g-a) ("gdn_beta" g-b)
                                   ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                                   ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                                   ("proposed_commit_len" 2)
                                   ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd 4))
                                   ("attn_mixed_q4_plan" (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 a-rd btier0 2 2 0.4 4))
                                   ("attn_q" a-q)
                                   ("attn_kept_out" (make-u32vector (fxarithmetic-shift-right nq 1) 0))
                                   ("attn_rdoms" a-rd) ("attn_kept" a-kp) ("attn_vis" a-vis)
                                   ("attn_out" (make-f32vector (* B H) 0.0))
                                   ("moe_probes" '((0 5 9 4000)))
                                   ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H 4))
                                   ("ffn_x" f-x) ("ffn_wq4k" f-w) ("ffn_out" (make-f32vector (* B M-ffn) 0.0))
                                   ("ffn_mode" mode)
                                   ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 4))
                                   ("vocab_x" v-x) ("vocab_wn" v-wn) ("vocab_eps" 1.0e-6)
                                   ("vocab_prepack" (make-u8vector pre-n 0))
                                   ("vocab_wq6k" v-w) ("vocab_cands" v-cnd) ("vocab_out" (make-f32vector (* B C) 0.0))
                                   ("vocab_mode" -1))))
                    (hash-get
                      (with-oopp-effect-policy
                        (list (make-sse-disconnect-abort-handler (lambda (_) #t))
                              (make-pressure-adaptive-kv-backend-handler)
                              (make-hysteresis-block-migration-handler hpol)
                              (make-delta-strata-resolver-handler reg)
                              (make-exfold-cold-expert-handler spine '(2) extbl)
                              (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                              (make-epistemic-vocab-entropy-handler 'allow)
                              (make-gdn-commit-policy-handler #f))
                        (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)))
                      "trace")))))
          ;; Wave 1: demotes `fp32 -> mixed-q4` (`seq=8` on interior), then evaluates 5 probes:
          ;;   (0 0 0 10)     -> sink anchor RT-1 immune -> noop
          ;;   (0 15 0 10)    -> local anchor RT-1 immune -> noop
          ;;   (0 4 800 10)   -> deadband (300 < 800 < 1500) -> noop
          ;;   (0 5 2000 1)   -> cooldown (1 < 2) -> noop
          ;;   (0 6 2000 5)   -> PROMOTE Q4->Q8 (`seq: 8 -> 12`, fills `max_hot_interior=1`!)
          ;;   (0 7 2500 5)   -> BLOCKED by `max_hot_interior=1` budget -> noop!
          (let* ((tr1 (run-mig 1 '((0 0 0 10) (0 15 0 10) (0 4 800 10)
                                   (0 5 2000 1) (0 6 2000 5) (0 7 2500 5))))
                 (ms1 (hash-get tr1 "block_migrations")))
            (check (hash-get ms1 "promoted") => 1)
            (check (hash-get ms1 "offloaded") => 0)
            (check (hash-get ms1 "noop") => 5)
            (check (hash-get ms1 "hot_blocks") => 9)   ;; 8 pinned + 1 interior
            (check (u32vector-ref bseq 0) => 4)        ;; sink untouched
            (check (u32vector-ref bseq 6) => 12)       ;; +4 Seqlock commit
            (check (u32vector-ref bseq 7) => 8))       ;; blocked by budget
          ;; Wave 2: cool down blk=6 (`mass=100 <= 300`, `elapsed=4 >= 2`) -> OFFLOAD Q8->Q4 (`seq: 12 -> 16`)
          (let* ((tr2 (run-mig 2 '((0 6 100 4))))
                 (ms2 (hash-get tr2 "block_migrations")))
            (check (hash-get ms2 "offloaded") => 1)
            (check (hash-get ms2 "hot_blocks") => 8)
            (check (u32vector-ref bseq 6) => 16)))))))
