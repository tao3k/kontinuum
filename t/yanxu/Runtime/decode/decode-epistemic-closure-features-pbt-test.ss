;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for Epistemic-Plane Closure Yuanxu Features:
;;;   1. `(emmu-kv +short-circuit-serving)` (`EpistemicBootBarrierIface`, `ShortCircuitServingPlaneIface`)
;;;   2. `(decode +sampler-config)` (`SamplerConfigIface`, deterministic seed/logprobs/validation)
;;;   3. `(decode +plan-repair-verifier)` (`PlanRepairIface`, `CandidateParallelExecutorIface`, `ProgramVerifierIface`)
;;;   4. `(decode +compute-dag-installer)` (`ComputeDagInstallerIface`, controller state & reset)
;;;   5. Thin `server/` leaf adapter parity & zero-`server/*` runtime isolation.

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/runtime/emmu-kv/interface
        :tao3k/kontinuum/runtime/wavefront/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/interface
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/interface scs-feat.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/objects scs-obj.)
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/types
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/boot-barrier
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/interface samp-feat.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/objects samp-obj.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/interface prv-feat.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/objects prv-obj.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/verifier
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/interface dag-feat.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/objects dag-obj.)
        :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/types
        :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/installer
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/boot-barrier srv-bb.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine srv-scs.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine srv-samp.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair srv-pr.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/program-verifiers srv-pv.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler srv-dag.))

(export decode-epistemic-closure-features-pbt-test)

(defstruct recording-parallel-executor
  ((workers-count : :fixnum)
   (invocations   : :fixnum))
  final: #t)

(defmethod {pool-workers recording-parallel-executor}
  (lambda (self)
    (recording-parallel-executor-workers-count self)))

(defmethod {adaptive-worker-count recording-parallel-executor}
  (lambda (_self (n : :fixnum) (_min-per-worker : :fixnum) (max-workers : :fixnum))
    (fxmin n max-workers)))

(defmethod {parallel-range! recording-parallel-executor}
  (lambda (self (_tag : :symbol) (n : :fixnum) work-fn
                (_min-per-worker : :fixnum) (_workers : :fixnum))
    (recording-parallel-executor-invocations-set!
      self (fx+ (recording-parallel-executor-invocations self) 1))
    (work-fn 0 #f 0 n)
    #t))

(def (%make-temp-store-dir (tag : :string)) => :string
  (let ((dir (string-append "/tmp/kontinuum-scs-pbt-" tag "-" (number->string (random-integer 1000000)))))
    (with-catch void (lambda () (create-directory dir)))
    dir))

(def decode-epistemic-closure-features-pbt-test
  (test-suite "epistemic-plane closure Yuanxu Features PBT"

    (test-case "all 4 Yuanxu Features are mounted in EmmuKv, WavefrontEngine, and EpistemicCollapse"
      (let ((emmu-feats (.@ EmmuKv features))
            (wf-feats   (.@ WavefrontEngine features))
            (dec-feats  (.@ EpistemicCollapse features)))
        (check (and (memq 'short-circuit-serving emmu-feats) #t) => #t)
        (check (and (memq 'sampler-config dec-feats) #t) => #t)
        (check (and (memq 'plan-repair-verifier dec-feats) #t) => #t)
        (check (and (memq 'compute-dag-installer wf-feats) #t) => #t)
        (check (procedure? (.@ scs-feat.Feature refine)) => #t)
        (check (procedure? (.@ samp-feat.Feature refine)) => #t)
        (check (procedure? (.@ prv-feat.Feature refine)) => #t)
        (check (procedure? (.@ dag-feat.Feature refine)) => #t)
        (let* ((sc-scope   ((.@ scs-feat.Feature refine) (.o)))
               (samp-scope ((.@ samp-feat.Feature refine) (.o)))
               (prv-scope  ((.@ prv-feat.Feature refine) (.o)))
               (dag-scope  ((.@ dag-feat.Feature refine) (.o))))
          (check (.@ (.@ sc-scope short-circuit-serving) feature) => 'emmu-kv-short-circuit-serving)
          (check (.@ (.@ samp-scope sampler-config) feature) => 'decode-sampler-config)
          (check (.@ (.@ prv-scope plan-repair-verifier) feature) => 'decode-plan-repair-verifier)
          (check (.@ (.@ dag-scope compute-dag-installer) feature) => 'decode-compute-dag-installer))))

    (test-case "(emmu-kv +short-circuit-serving): boot barrier, lifecycle & server leaf parity"
      (let* ((dir      (%make-temp-store-dir "boot"))
             (sp       (epistemic-serving-plane-create "mod-pbt" dir "m-pbt" "g-pbt" "abi-pbt" 32))
             (bb-iface (.@ scs-obj.EmmuKvShortCircuitServingExports boot-barrier-iface))
             (sp-iface (.@ scs-obj.EmmuKvShortCircuitServingExports serving-plane-iface)))
        (check (EpistemicBootBarrierIface? bb-iface) => #t)
        (check (ShortCircuitServingPlaneIface? sp-iface) => #t)
        ;; Before boot, barrier is closed and online? is false.
        (check (EpistemicBootBarrierIface-ready? bb-iface (epistemic-serving-plane-emmu sp)) => #f)
        (check (ShortCircuitServingPlaneIface-online? sp-iface sp) => #f)
        (check (srv-scs.epistemic-serving-plane-online? sp) => #f)
        ;; Boot via typed `:std/interface`.
        (let ((boot-res (ShortCircuitServingPlaneIface-boot! sp-iface sp 1 #f)))
          (check (.@ boot-res pre-hydration-blocked?) => #t)
          (check (.@ boot-res slab-ready?) => #t)
          (check (.@ boot-res runtime-online?) => #t))
        (check (EpistemicBootBarrierIface-ready? bb-iface (epistemic-serving-plane-emmu sp)) => #t)
        (check (srv-bb.epistemic-boot-barrier-ready? (epistemic-serving-plane-emmu sp)) => #t)
        (check (ShortCircuitServingPlaneIface-online? sp-iface sp) => #t)
        ;; Metrics via interface & leaf parity.
        (let ((m (ShortCircuitServingPlaneIface-metrics sp-iface sp 1.0)))
          (check (.@ m online?) => #t)
          (check (.@ m effect-ledger-safe?) => #t)
          (check (.@ m handoff-safe?) => #t)
          (check (.@ m config-fence-safe?) => #t))
        ;; Exact-once shutdown fence.
        (check (ShortCircuitServingPlaneIface-close! sp-iface sp) => #t)
        (check (ShortCircuitServingPlaneIface-close! sp-iface sp) => #f)
        (check (ShortCircuitServingPlaneIface-closed? sp-iface sp) => #t)
        (check (ShortCircuitServingPlaneIface-online? sp-iface sp) => #f)
        (check (eq? srv-scs.epistemic-serving-plane-create epistemic-serving-plane-create) => #t)
        (check (eq? srv-bb.epistemic-boot-barrier-ready? epistemic-boot-barrier-ready?) => #t)))

    (test-case "(decode +sampler-config): PBT validation, choice-seed determinism & logprobs parity"
      (let ((iface (.@ samp-obj.DecodeSamplerConfigExports sampler-config-iface)))
        (check (SamplerConfigIface? iface) => #t)
        (check (eq? srv-samp.parse-sampling-params parse-sampling-params) => #t)
        (check (eq? srv-samp.validate-sampling-request validate-sampling-request) => #t)
        ;; Invalid ranges fail closed.
        (check (string? (SamplerConfigIface-validate-request iface (hash ("temperature" 2.5)))) => #t)
        (check (string? (SamplerConfigIface-validate-request iface (hash ("top_p" 0.0)))) => #t)
        (check (string? (SamplerConfigIface-validate-request iface (hash ("top_k" -1)))) => #t)
        (check (string? (SamplerConfigIface-validate-request iface (hash ("repetition_penalty" 0.5)))) => #t)
        (check (string? (SamplerConfigIface-validate-request iface (hash ("logit_bias" (hash ("abc" 1.0)))))) => #t)
        ;; Property check across 64 randomized valid parameter sets.
        (let lp ((i 0))
          (when (fx< i 64)
            (let* ((temp (* 0.03 i))
                   (tp   (min 1.0 (+ 0.1 (* 0.015 i))))
                   (rp   (+ 1.0 (* 0.01 (modulo i 20))))
                   (req  (hash ("temperature" temp)
                               ("top_p" tp)
                               ("top_k" (modulo i 40))
                               ("repetition_penalty" rp)
                               ("seed" (+ 1000 i))
                               ("logprobs" #t)
                               ("top_logprobs" (fxmin 5 (modulo i 7)))))
                   (err  (SamplerConfigIface-validate-request iface req))
                   (sp   (SamplerConfigIface-parse-params iface req 42))
                   (sp0  (SamplerConfigIface-with-choice-seed iface sp 0))
                   (sp1  (SamplerConfigIface-with-choice-seed iface sp 1))
                   (sp1b (SamplerConfigIface-with-choice-seed iface sp 1)))
              (check err => #f)
              (check (sampling-params? sp) => #t)
              (check (SamplerConfigIface-needs-host-sampler? iface sp) => #t)
              (check (eq? sp0 sp) => #t)
              (check (= (sampling-params-seed sp1) (sampling-params-seed sp1b)) => #t)
              (check (not (= (sampling-params-seed sp1) (sampling-params-seed sp))) => #t))
            (lp (fx+ i 1))))
        ;; OpenAI chat vs completions logprobs format.
        (let* ((entries (list (hash ("token" "ok") ("logprob" -0.25)
                                    ("top_logprobs" (list (hash ("token" "ok") ("logprob" -0.25)))))))
               (chat-obj (SamplerConfigIface-build-openai-logprobs iface #t entries))
               (comp-obj (SamplerConfigIface-build-openai-logprobs iface #f entries)))
          (check (pair? (hash-ref chat-obj "content")) => #t)
          (check (equal? (hash-ref comp-obj "tokens") '("ok")) => #t))))

    (test-case "(decode +plan-repair-verifier): receipt builder, sequential & injected parallel executor"
      (let* ((pr-iface (.@ prv-obj.DecodePlanRepairVerifierExports plan-repair-iface))
             (pv-iface (.@ prv-obj.DecodePlanRepairVerifierExports program-verifier-iface))
             (rec-exec (make-recording-parallel-executor 4 0))
             (exec-if  (CandidateParallelExecutorIface rec-exec))
             (vspec    (make-verifier-spec "contains_all" '() '("ALPHA") '() #f #f #f #f #f 500)))
        (check (PlanRepairIface? pr-iface) => #t)
        (check (ProgramVerifierIface? pv-iface) => #t)
        (check (eq? srv-pr.build-repair-receipt-obj build-repair-receipt-obj) => #t)
        (check (eq? srv-pv.verify-single-candidate verify-single-candidate) => #t)
        ;; Repair receipt accounting invariant.
        (let ((rcpt (PlanRepairIface-build-receipt-obj
                      pr-iface
                      '((accepted? . #t)
                        (repairs . 1)
                        (ckpt-step . 12)
                        (prefix-preserved . "prefix")
                        (repaired-suffix . "suffix")
                        (violations . (((rule . "digits") (offending . "99") (rollback-step . 12))))
                        (plen . 20)
                        (recompute-toks . 4)
                        (n-gen . 16)
                        (cow-copy-blocks . 2)
                        (check-ms . 0.123)
                        (restore-ms . 0.456)
                        (recompute-ms . 1.234)
                        (release-ms . 0.05)))))
          (check (hash-ref rcpt "accepted") => #t)
          (check (hash-ref rcpt "tokens_saved_vs_resubmit") => 32)
          (check (hash-ref rcpt "tokens_saved_vs_prefix_cache") => 12))
        ;; Verifier reset + sequential + injected executor dispatch.
        (ProgramVerifierIface-reset-metrics! pv-iface)
        (let ((r1 (ProgramVerifierIface-verify-single pv-iface vspec "hello ALPHA world"))
              (r2 (ProgramVerifierIface-verify-single pv-iface vspec "hello BETA world")))
          (check (vector-ref r1 0) => #t)
          (check (vector-ref r2 0) => #f))
        (let ((seq-res (ProgramVerifierIface-verify-batch!
                         pv-iface vspec (vector "ALPHA-1" "NOPE" "ALPHA-2") -1 #f)))
          (check (vector-ref (vector-ref seq-res 0) 0) => #t)
          (check (vector-ref (vector-ref seq-res 1) 0) => #f)
          (check (vector-ref (vector-ref seq-res 2) 0) => #t))
        (let ((par-res (ProgramVerifierIface-verify-batch!
                         pv-iface vspec (vector "ALPHA-A" "ALPHA-B" "MISS" "ALPHA-C") 4 exec-if)))
          (check (recording-parallel-executor-invocations rec-exec) => 1)
          (check (vector-ref (vector-ref par-res 0) 0) => #t)
          (check (vector-ref (vector-ref par-res 2) 0) => #f)
          (check (vector-ref (vector-ref par-res 3) 0) => #t))
        (let ((m (ProgramVerifierIface-metrics pv-iface)))
          (check (hash-ref m "verifications_total") => 9)
          (check (hash-ref m "verifications_passed") => 6)
          (check (hash-ref m "verifications_failed") => 3)
          (check (hash-ref m "parallel_verify_waves") => 1))))

    (test-case "(decode +compute-dag-installer): interface contract & server leaf identity"
      (let ((iface (.@ dag-obj.DecodeComputeDagInstallerExports compute-dag-installer-iface)))
        (check (ComputeDagInstallerIface? iface) => #t)
        (ComputeDagInstallerIface-reset-controller! iface)
        (check (ComputeDagInstallerIface-hotswap-count iface) => 0)
        (check (ComputeDagInstallerIface-current-plan iface) => #f)
        (check (eq? srv-dag.sync-engine-dag-regime! sync-engine-dag-regime!) => #t)
        (check (eq? srv-dag.install-lowered-dag-on-engine! install-lowered-dag-on-engine!) => #t)
        (check (eq? srv-dag.scheme-dag-health-payload scheme-dag-health-payload) => #t)))))
