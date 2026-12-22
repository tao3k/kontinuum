;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration, Offensive CEGCD, Executable Quint Trace-Refinement, PBT,
;;; O-const, and Microbench Suite for Waves D + E:
;;; Space-Like M-Cone Parallel Curry-Howard Hole-Filling Actor-Effect Kernel.
;;;
;;; Strictly ZERO `Any`, ZERO `ObjectContract.`, ZERO C/FFI imports.

(import :std/test
        :std/io
        :std/interface
        :std/encoding/json
        :std/encoding/utf8
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .mix .@)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export mcone-spec-test
        wave-de-mcone-hole-actor-effect-ceiling-test)

(def %json-opts (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

(defstruct mcone-mem-sse-writer
  (chunks-box)
  final: #t)

(implement Writer mcone-mem-sse-writer
  (write
    (lambda (self u8 start end)
      (let ((n (fx- end start)))
        (when (fx> n 0)
          (let ((copy (make-u8vector n 0)))
            (subu8vector-move! u8 start end copy 0)
            (set-box! (mcone-mem-sse-writer-chunks-box self)
                      (cons (utf8->string copy)
                            (unbox (mcone-mem-sse-writer-chunks-box self))))))
        n)))
  (close (lambda (_self) (void))))

;; In-memory `BufferedWriter` capturing real `0 B/op` `LiveSseSpanEmitter` bytes.
(def (%make-capture-sse-writer)
  (let* ((cb  (box '()))
         (raw (make-mcone-mem-sse-writer cb))
         (w   (open-buffered-writer (Writer raw))))
    (values w (lambda ()
                (BufferedWriter-flush w)
                (apply string-append (reverse (unbox cb)))))))

;; Deterministic script oracle for mixed R1 forced + R3 GPU hole testing.
(defstruct script-hole-oracle
  ((forced-toks : :vector)
   (cursor      : :fixnum))
  final: #t)

(implement SpanOracleIface script-hole-oracle
  (probe-forced-span!
    (lambda (self _cur-tok out-s32 cap)
      (using (o self :- script-hole-oracle)
        (let* ((tot (vector-length o.forced-toks))
               (rem (fx- tot o.cursor))
               (cnt (fxmin rem cap)))
          (let lp ((i 0))
            (when (fx< i cnt)
              (s32vector-set! out-s32 i (:- (vector-ref o.forced-toks (fx+ o.cursor i)) :fixnum))
              (lp (fx+ i 1))))
          (set! o.cursor (fx+ o.cursor cnt))
          cnt))))
  (probe-closed-set! (lambda (_self _ct _out _cap) 0))
  (advance-token!    (lambda (_self _tok) (void)))
  (reset-oracle!     (lambda (self) (set! (script-hole-oracle-cursor self) 0) (void))))

(def (%make-script-hole-oracle (toks : :vector))
  (SpanOracleIface (make-script-hole-oracle toks 0)))

(def (%read-file-lines (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))))

(def (%str-find (s : :string) (pat : :string) (from : :fixnum := 0))
  (let ((slen (string-length s))
        (plen (string-length pat)))
    (if (or (fx<= plen 0) (fx> (fx+ from plen) slen))
      #f
      (let lp ((i from))
        (cond
         ((fx> (fx+ i plen) slen) #f)
         ((let cmp ((j 0))
            (cond
             ((fx>= j plen) #t)
             ((char=? (string-ref s (fx+ i j)) (string-ref pat j)) (cmp (fx+ j 1)))
             (else #f)))
          i)
         (else (lp (fx+ i 1))))))))

(def (%strip-line-comment (ln : :string)) => :string
  (let ((n (string-length ln)))
    (:- (let lp ((i 0) (in-s? #f) (esc? #f))
          (cond
           ((fx>= i n) ln)
           (esc? (lp (fx+ i 1) in-s? #f))
           (in-s? (let ((c (string-ref ln i)))
                    (cond ((char=? c #\\) (lp (fx+ i 1) #t #t))
                          ((char=? c #\") (lp (fx+ i 1) #f #f))
                          (else (lp (fx+ i 1) #t #f)))))
           (else (let ((c (string-ref ln i)))
                   (cond ((char=? c #\") (lp (fx+ i 1) #t #f))
                         ((char=? c #\;) (substring ln 0 i))
                         (else (lp (fx+ i 1) #f #f)))))))
        :string)))

(def (%file-has-substr? (lines : :list) (needle : :string))
  (let lp ((xs lines))
    (cond
     ((null? xs) #f)
     ((%str-find (%strip-line-comment (car xs)) needle 0) #t)
     (else (lp (cdr xs))))))

(def (%count-sse-done (sse-str : :string))
  (let ((pat "data: [DONE]"))
    (let lp ((i 0) (cnt 0))
      (let ((idx (%str-find sse-str pat i)))
        (if idx (lp (fx+ idx (string-length pat)) (fx+ cnt 1)) cnt)))))

(def (%tok->piece (tid : :fixnum)) => :string
  (case tid
    ((10) "compute_sum")
    ((11) "42")
    ((12) "(+ a b)")
    ((13) "\"ok\"")
    ((14) "alpha_fn")
    ((15) "(def broken")   ;; intentionally unbalanced S-exp for contract fail test
    ((16) "true")
    ((17) "99")
    ((18) "helper_id")
    ((19) "(fx+ x 1)")
    (else "tok")))

(def (%make-default-mcone-lease-vec)
  (s64vector 256 1200 4000 1))

;; Batched wave actuator mapping each hole-id to its deterministic target token
;; in ONE SINGLE coalesced GPU wave (with certified MSB bit-plane bounds!).
(def (%make-one-wave-batched-actuator (hole-tok-table : :vector)
                                      (msb1 : :fixnum := 1200)
                                      (msb2 : :fixnum := 300)
                                      (errb : :fixnum := 150))
  (let ((calls-b (make-atomic-fxbox 0))
        (max-b-b (make-atomic-fxbox 0)))
    (values
      (make-closure-batched-wave-actuator-iface
        (lambda (hids _svecs _slens _dvecs _dlens _cmasks bn _mflags)
          (atomic-fxbox-fetch-add! calls-b 1 (memory-order acquire-release))
          (let ((prev (atomic-fxbox-ref max-b-b (memory-order acquire))))
            (when (fx> bn prev)
              (atomic-fxbox-set! max-b-b bn (memory-order release))))
          (let ((rv (make-vector bn #f)))
            (let lp ((i 0))
              (when (fx< i bn)
                (let* ((hid (s32vector-ref hids i))
                       (tok (if (and (fx>= hid 0) (fx< hid (vector-length hole-tok-table)))
                              (:- (vector-ref hole-tok-table hid) :fixnum)
                              10)))
                  (vector-set! rv i (vector 0 tok 180 #t msb1 msb2 errb)))
                (lp (fx+ i 1))))
            (vector rv 20000000 bn bn))))
      calls-b
      max-b-b)))

(def wave-de-mcone-hole-actor-effect-ceiling-test
  (test-suite "Waves D+E: Space-Like M-Cone Parallel Curry-Howard Hole-Filling Actor-Effect Kernel"

    (test-case "1. Static hygiene, 4-mode compile-time hole effect manifests, and CLOS-MOP .mix extension"
      (let ((files '("runtime/epistemic-collapse/features/mcone-hole-mop/engine.ss"
                     "runtime/residency/features/hole-dag-actors/effects.ss"
                     "runtime/residency/features/hole-dag-actors/actor.ss")))
        (for-each
          (lambda (f)
            (let ((lns (%read-file-lines f)))
              (check (fx<= (length lns) 800) => #t)
              (check (%file-has-substr? lns "ObjectContract.") => #f)
              (check (%file-has-substr? lns "(.cc ") => #f)
              (check (%file-has-substr? lns "ADR-") => #f)
              (check (%file-has-substr? lns "ffi-gpu-device") => #f)))
          files))
      ;; Verify compile-time KUse lattice classification on BOTH manifests!
      (let* ((tm +tail-hole-effects-manifest+)
             (fm +full-hole-dag-effects-manifest+)
             (tmodes (cdr (assq 'modes tm)))
             (fmodes (cdr (assq 'modes fm))))
        (check (cdr (assq 'dispatch-kind tm)) => 'tail)
        (check (cdr (assq 'emit-hole-skeleton tmodes)) => 'tail-resumptive)
        (check (cdr (assq 'resolve-hole-span tmodes)) => 'tail-resumptive)
        (check (cdr (assq 'verify-hole-contract tmodes)) => 'tail-resumptive)
        (check (cdr (assq 'commit-hole-span tmodes)) => 'tail-resumptive)
        (check (cdr (assq 'emit-hole-skeleton fmodes)) => 'tail-resumptive)
        (check (cdr (assq 'resolve-hole-span fmodes)) => 'tail-resumptive)
        (check (cdr (assq 'verify-hole-contract fmodes)) => 'tail-resumptive)
        (check (cdr (assq 'commit-hole-span fmodes)) => 'tail-resumptive)
        (check (cdr (assq 'abort-hole-dag fmodes)) => 'abort-only)
        (check (and (memq (cdr (assq 'await-mcone-wave fmodes)) '(one-shot multi-shot)) #t) => #t)
        (check (cdr (assq 'speculate-hole-branch fmodes)) => 'multi-shot))
      ;; Verify Plane-1 CLOS-MOP open extensibility via `.mix`
      (let* ((custom-reg (.mix (.o regime-symbol: 'custom-strict-mcone) MConeCodingEditRegime.))
             (hspec (make-typed-hole-spec
                      0 "fn" 'identifier 1 (fxarithmetic-shift-left 1 12) 1 4
                      (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) "")))
        (check (verify-hole-type-contract custom-reg hspec "valid_fn_name") => #t)
        (check (verify-hole-type-contract custom-reg hspec "bad fn name!") => #f)))

    (test-case "2. Space-like non-interference prover & progressive bit-plane 0-ULP interval oracle"
      (let ((h0 (make-typed-hole-spec 0 "a" 'identifier 1 #x1000 1 2 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
            (h1 (make-typed-hole-spec 1 "b" 'identifier 1 #x2000 1 2 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
            (h-overlap (make-typed-hole-spec 2 "c" 'identifier 1 #x1000 1 2 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
            (h-rw-dep  (make-typed-hole-spec 3 "d" 'identifier #x1001 #x4000 1 2 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
            (h-zero-w  (make-typed-hole-spec 4 "e" 'identifier 1 0 1 2 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) "")))
        (check (certify-mcone-non-interference? (vector h0 h1)) => #t)
        (check (certify-mcone-non-interference? (vector h0 h-overlap)) => #f)
        (check (certify-mcone-non-interference? (vector h0 h-rw-dep)) => #f)
        (check (certify-mcone-non-interference? (vector h0 h-zero-w)) => #f))
      (let ((bpo (make-msb-bitplane-interval-oracle-iface)))
        (using (bp bpo :- BitPlaneIntervalOracleIface)
          ;; 1000 - 100 = 900 > 600 + 100 = 700 -> 0-ULP certified!
          (check (bp.certify-msb-argmax? 1000 600 100) => #t)
          ;; Touching boundary (800 - 100 = 700 == 600 + 100) -> fail-closed LSB fallback!
          (check (bp.certify-msb-argmax? 800 600 100) => #f)
          ;; Negative errBound -> fail-closed!
          (check (bp.certify-msb-argmax? 1000 100 -1) => #f))))

    (test-case "3. CEGCD pure deterministic skeleton turn: 0 holes -> 0 GPU waves + refinement verified"
      (let ((sup (start-mcone-hole-supervisor!)))
        (unwind-protect
          (let-values (((dag reg _sig)
                        (compile-mcone-hole-dag-from-openai
                          (hash ("messages" (list (hash ("role" "user") ("content" "emit boilerplate")))))
                          "(def (const-answer) 42)"
                          (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup))))
                       ((w get-sse) (%make-capture-sse-writer)))
            (let-values (((em _raw) (make-sse-span-emitter-iface w 0))
                         ((act calls-b _mb) (%make-one-wave-batched-actuator (vector))))
              (let* ((treq (make-mcone-turn-request
                             "mcone-skel-0" "qwen-test" #t dag reg em act
                             (make-msb-bitplane-interval-oracle-iface)
                             %tok->piece '(-1) (%make-default-mcone-lease-vec)
                             20000000 #f #f #f))
                     (rcpt (serve-openai-mcone-turn-actor! sup treq))
                     (sse  (get-sse)))
                (check (mcone-turn-receipt-status rcpt) => 'pure-skeleton)
                (check (mcone-turn-receipt-gpu-waves rcpt) => 0)
                (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 0)
                (check (mcone-turn-receipt-output-text rcpt) => "(def (const-answer) 42)")
                (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                (check (%count-sse-done sse) => 1)
                (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                (check (mcone-turn-receipt-lease-conserved? rcpt) => #t)
                (check (mcone-turn-receipt-refinement-verified? rcpt) => #t))))
          (stop-mcone-hole-supervisor! sup))))

    (test-case "4. Space-like M=4 parallel holes coalesce into 1 SINGLE GPU wave + 0 B/op Live SSE + mixed R1/R3 zero-deadlock"
      (let ((sup (start-mcone-hole-supervisor!)))
        (unwind-protect
          (begin
            ;; 4A: All 4 holes park their linear `effect-continuation`s and coalesce into 1 GPU wave!
            (let* ((tpl "(def ({{HOLE:fn:identifier}} a b) (let ((k {{HOLE:k:json-value}})) (values {{HOLE:body:sexp-body}} {{HOLE:tag:json-value}})))")
                   (dep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup))))
              (let-values (((dag reg _sig)
                            (compile-mcone-hole-dag-from-openai
                              (hash ("messages" (list (hash ("role" "user") ("content" "```scheme\n(def x 1)\n```")))))
                              tpl dep))
                           ((w get-sse) (%make-capture-sse-writer)))
                ;; Set max-tokens = 1 per hole so 1 coalesced wave completes all 4 holes!
                (let* ((hvec (mcone-hole-dag-holes dag))
                       (nh   (vector-length hvec))
                       (h1   (make-vector nh #f)))
                  (let lp ((i 0))
                    (when (fx< i nh)
                      (let ((hs (:- (vector-ref hvec i) typed-hole-spec)))
                        (vector-set! h1 i
                          (make-typed-hole-spec
                            (typed-hole-spec-id hs) (typed-hole-spec-name hs)
                            (typed-hole-spec-contract-kind hs)
                            (typed-hole-spec-read-cone hs) (typed-hole-spec-write-cone hs)
                            (typed-hole-spec-seed-tok hs) 1
                            (typed-hole-spec-span-oracle hs) (typed-hole-spec-span-drafter hs)
                            (typed-hole-spec-skeleton-after hs))))
                      (lp (fx+ i 1))))
                  (let ((dag1 (make-mcone-hole-dag
                                (mcone-hole-dag-regime-name dag)
                                (mcone-hole-dag-skeleton-prefix dag)
                                (mcone-hole-dag-skeleton-tokens dag)
                                h1 (mcone-hole-dag-non-interfering? dag) dep
                                (mcone-hole-dag-union-read-cone dag)
                                (mcone-hole-dag-union-write-cone dag))))
                    (let-values (((em _raw) (make-sse-span-emitter-iface w 0))
                                 ((act calls-b max-b-b) (%make-one-wave-batched-actuator (vector 10 11 12 13))))
                      (let* ((treq (make-mcone-turn-request
                                     "mcone-4way" "qwen-test" #t dag1 reg em act
                                     (make-msb-bitplane-interval-oracle-iface)
                                     %tok->piece '(-1) (%make-default-mcone-lease-vec)
                                     20000000 #f #f #f))
                             (rcpt (serve-openai-mcone-turn-actor! sup treq))
                             (sse  (get-sse))
                             (expected "(def (compute_sum a b) (let ((k 42)) (values (+ a b) \"ok\")))"))
                        (check (mcone-turn-receipt-status rcpt) => 'ok)
                        (check (mcone-turn-receipt-num-holes rcpt) => 4)
                        (check (mcone-turn-receipt-non-interfering? rcpt) => #t)
                        ;; CEGCD Core Proof: 4 parallel holes -> 1 SINGLE GPU WAVE!
                        (check (mcone-turn-receipt-gpu-waves rcpt) => 1)
                        (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 1)
                        (check (mcone-turn-receipt-max-batch-coalesced rcpt) => 4)
                        (check (atomic-fxbox-ref max-b-b (memory-order acquire)) => 4)
                        (check (mcone-turn-receipt-redundant-serial-waves rcpt) => 0)
                        (check (mcone-turn-receipt-bitplane-msb-certified rcpt) => 4)
                        (check (fl> (mcone-turn-receipt-effective-speedup-x rcpt) 4.0) => #t)
                        (check (mcone-turn-receipt-output-text rcpt) => expected)
                        (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                        (check (%count-sse-done sse) => 1)
                        (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                        (check (mcone-turn-receipt-lease-conserved? rcpt) => #t)
                        (check (mcone-turn-receipt-refinement-verified? rcpt) => #t)))))))

            ;; 4B: Mixed R1 deterministic hole (0 GPU waves) + 2 parked GPU holes (coalesced into 1 wave!)
            (let* ((dep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup)))
                   (h0 (make-typed-hole-spec 0 "fn" 'identifier 1 #x1000 1 1 (%make-script-hole-oracle (vector 14)) (make-bypass-span-drafter-iface) " => "))
                   (h1 (make-typed-hole-spec 1 "v1" 'json-value 1 #x2000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) " + "))
                   (h2 (make-typed-hole-spec 2 "v2" 'json-value 1 #x4000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ";"))
                   (dag (make-mcone-hole-dag 'mcone-coding-edit "fn " 2 (vector h0 h1 h2) #t dep 1 #x7000)))
              (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                           ((act calls-b max-b-b) (%make-one-wave-batched-actuator (vector 14 16 17))))
                (let* ((treq (make-mcone-turn-request
                               "mcone-mixed" "qwen-test" #t dag MConeCodingEditRegime. em act
                               (make-msb-bitplane-interval-oracle-iface)
                               %tok->piece '(-1) (%make-default-mcone-lease-vec)
                               20000000 #t #f #f)) ;; also exercises multi-shot COW branch speculation!
                       (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                  (check (mcone-turn-receipt-status rcpt) => 'ok)
                  (check (mcone-turn-receipt-gpu-waves rcpt) => 1)
                  (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 1)
                  (check (atomic-fxbox-ref max-b-b (memory-order acquire)) => 2)
                  (check (fx>= (mcone-turn-receipt-actor-forks rcpt) 2) => #t)
                  (check (mcone-turn-receipt-output-text rcpt) => "fn alpha_fn => true + 99;")
                  (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                  (check (mcone-turn-receipt-lease-conserved? rcpt) => #t)
                  (check (mcone-turn-receipt-refinement-verified? rcpt) => #t)))))
          (stop-mcone-hole-supervisor! sup))))

    (test-case "5. Adversarial concurrent DRED mid-barrier invalidation: 0 GPU waves wasted, 0 stale resumes"
      (let ((sup (start-mcone-hole-supervisor!)))
        (unwind-protect
          (let* ((dep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup)))
                 (h0 (make-typed-hole-spec 0 "a" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ","))
                 (h1 (make-typed-hole-spec 1 "b" 'identifier 1 #x2000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ","))
                 (h2 (make-typed-hole-spec 2 "c" 'identifier 1 #x4000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
                 (dag (make-mcone-hole-dag 'mcone-coding-edit "[" 1 (vector h0 h1 h2) #t dep 1 #x7000)))
            (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                         ((act calls-b _mb) (%make-one-wave-batched-actuator (vector 10 14 18))))
              (let* ((dred-hook (lambda (sp svec trec)
                                  (mcone-supervisor-trigger-dred-invalidation! sp svec trec)))
                     (treq (make-mcone-turn-request
                             "mcone-dred-adv" "qwen-test" #t dag MConeCodingEditRegime. em act
                             (make-msb-bitplane-interval-oracle-iface)
                             %tok->piece '(-1) (%make-default-mcone-lease-vec)
                             20000000 #f #f dred-hook))
                     (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                (check (mcone-turn-receipt-status rcpt) => 'dred-invalidated)
                (check (mcone-turn-receipt-finish-reason rcpt) => 'dred_invalidated)
                ;; ZERO GPU waves wasted on invalidated continuations!
                (check (mcone-turn-receipt-gpu-waves rcpt) => 0)
                (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 0)
                (check (mcone-turn-receipt-dred-invalidated-holes rcpt) => 3)
                (check (fx>= (mcone-turn-receipt-stale-resumes-rejected rcpt) 3) => #t)
                (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                (check (mcone-turn-receipt-lease-conserved? rcpt) => #t)
                (check (mcone-turn-receipt-refinement-verified? rcpt) => #t))))
          (stop-mcone-hole-supervisor! sup))))

    (test-case "6. Adversarial Curry-Howard contract fail, 4D lease saturation, and interfering cones fail closed"
      (let ((sup (start-mcone-hole-supervisor! uma-cap-mib: 512)))
        (unwind-protect
          (let ((dep (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup))))
            ;; 6A: Hole 1 returns unbalanced S-exp token 15 ("(def broken") -> contract_unsat abort!
            (let* ((h0 (make-typed-hole-spec 0 "fn" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) " "))
                   (h1 (make-typed-hole-spec 1 "bd" 'sexp-body  1 #x2000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
                   (dag (make-mcone-hole-dag 'mcone-coding-edit "(" 1 (vector h0 h1) #t dep 1 #x3000)))
              (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                           ((act _cb _mb) (%make-one-wave-batched-actuator (vector 10 15))))
                (let* ((treq (make-mcone-turn-request
                               "mcone-contract-fail" "qwen-test" #t dag MConeCodingEditRegime. em act
                               (make-msb-bitplane-interval-oracle-iface)
                               %tok->piece '(-1) (%make-default-mcone-lease-vec)
                               20000000 #f #f #f))
                       (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                  (check (mcone-turn-receipt-status rcpt) => 'aborted)
                  (check (mcone-turn-receipt-finish-reason rcpt) => 'contract_unsat)
                  (check (fx>= (mcone-turn-receipt-contract-failures rcpt) 1) => #t)
                  (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                  (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                  (check (mcone-turn-receipt-lease-conserved? rcpt) => #t)
                  (check (mcone-turn-receipt-refinement-verified? rcpt) => #t))))
            ;; 6B: Saturated 4D UMA lease -> pressure_abort fail-closed!
            (let* ((l-if (:- (mcone-hole-supervisor-lease-iface sup) LeaseLedgerIface))
                   (hold (using (lg l-if :- LeaseLedgerIface)
                           (lg.acquire! 'hog (s64vector 400 0 0 0) #f '())))
                   (lh   (lease-decision-handle hold)))
              (unwind-protect
                (let* ((h0 (make-typed-hole-spec 0 "fn" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
                       (dag (make-mcone-hole-dag 'mcone-coding-edit "" 0 (vector h0) #t dep 1 #x1000)))
                  (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                               ((act _cb _mb) (%make-one-wave-batched-actuator (vector 10))))
                    (let* ((treq (make-mcone-turn-request
                                   "mcone-pressure" "qwen-test" #t dag MConeCodingEditRegime. em act
                                   (make-msb-bitplane-interval-oracle-iface)
                                   %tok->piece '(-1) (%make-default-mcone-lease-vec)
                                   20000000 #f #f #f))
                           (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                      (check (mcone-turn-receipt-status rcpt) => 'aborted)
                      (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                      (check (mcone-turn-receipt-active-hole-actors rcpt) => 0)
                      (check (mcone-turn-receipt-lease-conserved? rcpt) => #t))))
                (when (lease-handle? lh)
                  (using (lg l-if :- LeaseLedgerIface)
                    (lg.release! lh)))))
            ;; 6C: Interfering write cones fail closed before spawning!
            (let* ((h0 (make-typed-hole-spec 0 "a" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
                   (h1 (make-typed-hole-spec 1 "b" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
                   (dag (make-mcone-hole-dag 'mcone-coding-edit "" 0 (vector h0 h1) #f dep 1 #x1000)))
              (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                           ((act calls-b _mb) (%make-one-wave-batched-actuator (vector 10 14))))
                (let* ((treq (make-mcone-turn-request
                               "mcone-interf" "qwen-test" #t dag MConeCodingEditRegime. em act
                               (make-msb-bitplane-interval-oracle-iface)
                               %tok->piece '(-1) (%make-default-mcone-lease-vec)
                               20000000 #f #f #f))
                       (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                  (check (mcone-turn-receipt-status rcpt) => 'aborted)
                  (check (mcone-turn-receipt-finish-reason rcpt) => 'interference_rejected)
                  (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 0)
                  (check (mcone-turn-receipt-done-emitted-count rcpt) => 1)
                  (check (mcone-turn-receipt-refinement-verified? rcpt) => #t)))))
          (stop-mcone-hole-supervisor! sup))))

    (test-case "7. Unified Prometheus 128B still collectors, 48-trial PBT, O-const scaling, and 0-GC tail microbench"
      ;; 7A: Prometheus exposition contains all 3 new Wave E collectors
      (let ((prom-lines (build-std-telemetry-prometheus-metrics)))
        (check (and (let lp ((xs prom-lines))
                      (and (pair? xs)
                           (or (%str-find (car xs) "mcone_mop_dags_compiled" 0)
                               (lp (cdr xs))))) #t) => #t)
        (check (and (let lp ((xs prom-lines))
                      (and (pair? xs)
                           (or (%str-find (car xs) "hole_eff_coalesced_batch" 0)
                               (lp (cdr xs))))) #t) => #t)
        (check (and (let lp ((xs prom-lines))
                      (and (pair? xs)
                           (or (%str-find (car xs) "mcone_actor_coalesced_waves" 0)
                               (lp (cdr xs))))) #t) => #t))

      ;; 7B: In-place telemetry reset + 0-GC tail-resumptive hole-effect & bit-plane microbench
      (reset-mcone-actor-telemetry!)
      (check (cdr (assq 'turns-completed (mcone-actor-telemetry-snapshot))) => 0)
      (let* ((bpo (make-msb-bitplane-interval-oracle-iface))
             (h0  (make-typed-hole-spec 0 "x" 'identifier 1 #x1000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
             (h1  (make-typed-hole-spec 1 "y" 'identifier 1 #x2000 1 1 (make-noop-span-oracle-iface) (make-bypass-span-drafter-iface) ""))
             (hv  (vector h0 h1))
             (ev  (make-hole-skeleton-emit-effect "x" 1)))
        (with-tail-hole-effects
          (lambda (_s) 1)
          (lambda (_r) (make-hole-resolve-span-result 'r1-forced 1 0))
          (lambda (_v) #t)
          (lambda (_c) #t)
          (lambda ()
            ;; Warmup
            (let lp ((i 0))
              (when (fx< i 200)
                (certify-mcone-non-interference? hv)
                (using (bp bpo :- BitPlaneIntervalOracleIface) (bp.certify-msb-argmax? 1200 300 100))
                (perform-emit-hole-skeleton! ev)
                (lp (fx+ i 1))))
            (##gc)
            (let* ((g0  (f64vector-ref (##process-statistics) 6))
                   (tot (let lp ((i 0) (acc 0))
                          (if (fx>= i 4000)
                            acc
                            (begin
                              (certify-mcone-non-interference? hv)
                              (using (bp bpo :- BitPlaneIntervalOracleIface) (bp.certify-msb-argmax? 1200 300 100))
                              (lp (fx+ i 1) (fx+ acc (perform-emit-hole-skeleton! ev)))))))
                   (dgc (- (f64vector-ref (##process-statistics) 6) g0)))
              (check tot => 4000)
              (check (= dgc 0.0) => #t))))))))

;; ============================================================================
;; Declarative `Std.Testing` PBT (48 Trials) + `O-const` + Benchmark Spec
;; ============================================================================

(define-algorithm-spec MConeHoleActorEffectSpec. [AlgorithmVerificationSpec.]
  (engine: MConeHoleEngine.)
  (feature: 'mcone-hole-serving-engine)

  (properties
    (property "mcone-hole-actor-effect-satisfies-quint-refinement-and-cegcd" (spec)
      (trials: 48)
      (seed: 20261209)
      ((nh        (gen-fixnum-range 0 4))
       (dred-roll (gen-fixnum-range 0 4))
       (bad-roll  (gen-fixnum-range 0 4)))
      (let* ((do-dred (and (fx> nh 0) (fx= dred-roll 0)))
             (do-bad  (and (fx> nh 0) (not do-dred) (fx= bad-roll 0)))
             (sup     (start-mcone-hole-supervisor!)))
        (unwind-protect
          (let* ((dep  (epistemic-backbone-dred-epoch (mcone-hole-supervisor-backbone sup)))
                 (hvec (make-vector nh #f))
                 (tvec (make-vector nh 10)))
            (let mk ((i 0))
              (when (fx< i nh)
                (let ((wb (fxarithmetic-shift-left 1 (fx+ 12 i))))
                  (vector-set! hvec i
                    (make-typed-hole-spec
                      i (string-append "h" (number->string i))
                      (if (and do-bad (fx= i 0)) 'sexp-body 'identifier)
                      1 wb 1 1
                      (make-noop-span-oracle-iface)
                      (make-bypass-span-drafter-iface) ";"))
                  (vector-set! tvec i (if (and do-bad (fx= i 0)) 15 10)))
                (mk (fx+ i 1))))
            (let ((dag (make-mcone-hole-dag 'mcone-coding-edit "skel:" 3 hvec #t dep 1 #xF000)))
              (let-values (((em _raw) (make-sync-buffer-span-emitter-iface))
                           ((act _cb _mb) (%make-one-wave-batched-actuator tvec)))
                (let* ((hook (and do-dred (lambda (sp sv tr) (mcone-supervisor-trigger-dred-invalidation! sp sv tr))))
                       (treq (make-mcone-turn-request
                               "pbt-mcone" "qwen-test" #t dag MConeCodingEditRegime. em act
                               (make-msb-bitplane-interval-oracle-iface)
                               %tok->piece '(-1) (%make-default-mcone-lease-vec)
                               20000000 #f #f hook))
                       (rcpt (serve-openai-mcone-turn-actor! sup treq)))
                  (and (mcone-turn-receipt-refinement-verified? rcpt)
                       (mcone-turn-receipt-lease-conserved? rcpt)
                       (fx= (mcone-turn-receipt-active-hole-actors rcpt) 0)
                       (fx= (mcone-turn-receipt-done-emitted-count rcpt) 1)
                       (or (not (fx= nh 0)) (fx= (mcone-turn-receipt-gpu-waves rcpt) 0))
                       (or (not do-dred) (fx= (mcone-turn-receipt-gpu-waves rcpt) 0))
                       (or (not (and (fx> nh 0) (not do-dred) (not do-bad)))
                           (and (eq? (mcone-turn-receipt-status rcpt) 'ok)
                                (fx= (mcone-turn-receipt-gpu-waves rcpt) 1))))))))
          (stop-mcone-hole-supervisor! sup)))))

  (complexity
    (law "tail-hole-effect-and-bitplane-oracle-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (let ((bpo (make-msb-bitplane-interval-oracle-iface))
              (ev  (make-hole-skeleton-emit-effect "x" 1)))
          (cons bpo ev)))
      (op: (ctx _n)
        (let ((bpo (car ctx))
              (ev  (cdr ctx)))
          (with-tail-hole-effects
            (lambda (_s) 1)
            (lambda (_r) (make-hole-resolve-span-result 'r1-forced 1 0))
            (lambda (_v) #t)
            (lambda (_c) #t)
            (lambda ()
              (let lp ((i 0) (acc 0))
                (if (fx>= i 128)
                  acc
                  (begin
                    (using (bp bpo :- BitPlaneIntervalOracleIface)
                      (bp.certify-msb-argmax? 1200 300 100))
                    (lp (fx+ i 1) (fx+ acc (perform-emit-hole-skeleton! ev))))))))))))

  (benchmarks
    (benchmark "tail-hole-effect-and-bitplane-zero-capture" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (cons (make-msb-bitplane-interval-oracle-iface)
              (make-hole-skeleton-emit-effect "x" 1)))
      (op: (ctx)
        (let ((bpo (car ctx))
              (ev  (cdr ctx)))
          (with-tail-hole-effects
            (lambda (_s) 1)
            (lambda (_r) (make-hole-resolve-span-result 'r1-forced 1 0))
            (lambda (_v) #t)
            (lambda (_c) #t)
            (lambda ()
              (let lp ((i 0) (acc 0))
                (if (fx>= i 32)
                  acc
                  (begin
                    (using (bp bpo :- BitPlaneIntervalOracleIface)
                      (bp.certify-msb-argmax? 1200 300 100))
                    (lp (fx+ i 1) (fx+ acc (perform-emit-hole-skeleton! ev)))))))))))))

(define-algorithm-test-suite mcone-spec-test
  "Wave D+E M-Cone Hole-Filling Actor-Effect Kernel `Std.Testing` PBT, O(1) & Benchmark Spec"
  MConeHoleActorEffectSpec.)
