;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/gemma/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/gemma/objects
        :tao3k/kontinuum/models/gemma/types)

(include "conformance-funflow-runner.ss")

(def (%profile-sym-for-idx pi)
  (if (fx= pi 0) 'gemma4-26b-a4b 'gemma4-31b-dense))

(.def (ModelsGemmaTypesAndProfileSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-gemma-types-and-profile-safety"
  source-path:          "models/gemma/types.ss"
  boundary-probe-id:    "models-gemma-types-and-profile-safety:bounds"
  concurrency-probe-id: "models-gemma-types-and-profile-safety:p8-storm"
  attack-probe-id:      "models-gemma-types-and-profile-safety:attack:bad-gemma-arch-or-sched"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((pi   (cf-jint (cf-jref st "profileIdx")))
           (nl   (cf-jint (cf-jref st "nLayers")))
           (ge   (cf-jint (cf-jref st "globalEvery")))
           (gl   (cf-jint (cf-jref st "globalLayers")))
           (sl   (cf-jint (cf-jref st "slidingLayers")))
           (tie  (cf-jbool (cf-jref st "tieLmHead")))
           (spm  (cf-jbool (cf-jref st "spmClean")))
           (nk   (cf-jint (cf-jref st "gdnNk")))
           (nv   (cf-jint (cf-jref st "gdnNv")))
           (geo  (gemma-canonical-geometry-lookup (%profile-sym-for-idx pi)))
           (prof (.mix (.o tie-lm-head: tie spm-clean: spm gdn-nk: nk gdn-nv: nv)
                       Gemma4Profile.)))
      (cf-assert-true! "replay-geo-hit" (list? geo))
      (cf-assert-eq! "replay-geo-nl" (car geo) nl)
      (cf-assert-eq! "replay-gl" (gemma-global-layer-count nl ge) gl)
      (cf-assert-eq! "replay-sl" (gemma-sliding-layer-count nl ge) sl)
      (cf-assert-true! "replay-gemma4-valid" (element? Gemma4ProfileProtoType prof))))

  boundary-check!:
  (lambda ()
    ;; 1. Live GemmaBase. & Gemma4Profile. prototypes
    (cf-assert-true! "live-base-ok" (element? GemmaBaseProtoType GemmaBase.))
    (cf-assert-false! "live-base-not-gemma4" (element? Gemma4ProfileProtoType GemmaBase.))
    (cf-assert-true! "live-gemma4-ok" (element? Gemma4ProfileProtoType Gemma4Profile.))
    (let ((gb GemmaBase.) (g4 Gemma4Profile.))
      (cf-assert-true! "live-scope-ok"
        (element? GemmaScopeType (.o GemmaBase.: gb Gemma4Profile.: g4))))

    ;; 2. O(1) eq? canonical geometry LUT & layer conservation
    (let ((g26 (gemma-canonical-geometry-lookup 'gemma4-26b-a4b))
          (g31 (gemma-canonical-geometry-lookup 'gemma4-31b-dense)))
      (cf-assert-eq! "g26-layers" (car g26) 30)
      (cf-assert-eq! "g31-layers" (car g31) 60)
      (cf-assert-false! "geo-unknown" (gemma-canonical-geometry-lookup 'gemma-unknown))
      (cf-assert-false! "geo-nonsym" (gemma-canonical-geometry-lookup "gemma4-26b-a4b")))
    (cf-assert-eq! "gl-30-6" (gemma-global-layer-count 30 6) 5)
    (cf-assert-eq! "sl-30-6" (gemma-sliding-layer-count 30 6) 25)
    (cf-assert-eq! "gl-eq-boundary" (gemma-global-layer-count 6 6) 1)
    (cf-assert-eq! "sl-eq-boundary" (gemma-sliding-layer-count 6 6) 5)
    (cf-assert-true! "gl-nl0" (cf-rejects-error? (lambda () (gemma-global-layer-count 0 6))))
    (cf-assert-true! "gl-ge0" (cf-rejects-error? (lambda () (gemma-global-layer-count 30 0))))
    (cf-assert-true! "gl-ge-gt-nl" (cf-rejects-error? (lambda () (gemma-global-layer-count 30 31))))

    ;; 3. All authorized mode hash-set values accepted
    (for-each (lambda (rm) (cf-assert-true! "rm-ok" (gemma-profile-spec-coherent? (.mix (.o residual-mode: rm) Gemma4Profile.))))
              '("standard" "hc-4stream"))
    (for-each (lambda (am) (cf-assert-true! "am-ok" (gemma-profile-spec-coherent? (.mix (.o attention-mode: am) Gemma4Profile.))))
              '("gqa" "swa-global" "hybrid-gdn-qsa"))
    (for-each (lambda (fm) (cf-assert-true! "fm-ok" (gemma-profile-spec-coherent? (.mix (.o ffn-mode: fm) Gemma4Profile.))))
              '("dense-swiglu" "parallel-dense-moe-geglu" "moe-shexp-swiglu"))
    (for-each (lambda (ct) (cf-assert-true! "ct-ok" (gemma-profile-spec-coherent? (.mix (.o chat-template: ct) Gemma4Profile.))))
              '("chatml" "qwen4-chatml" "gemma4-turn"))
    (cf-assert-true! "softcap-zero-ok"
      (gemma-profile-spec-coherent? (.mix (.o default-softcap: 0.0 eos-ids: '(0) template-tokens: '()) Gemma4Profile.)))

    ;; 4. Fail-closed rejections for every field & Gemma4 specialization clause
    (cf-assert-false! "non-obj" (gemma-profile-spec-coherent? 'not-obj))
    (cf-assert-false! "missing-slots" (gemma-profile-spec-coherent? (.o family: "gemma")))
    (cf-assert-false! "bad-family" (gemma-profile-spec-coherent? (.mix (.o family: "qwen") Gemma4Profile.)))
    (cf-assert-false! "empty-arch" (gemma-profile-spec-coherent? (.mix (.o arch: "") Gemma4Profile.)))
    (cf-assert-false! "empty-pfx" (gemma-profile-spec-coherent? (.mix (.o metadata-prefix: "") Gemma4Profile.)))
    (cf-assert-false! "bad-rm" (gemma-profile-spec-coherent? (.mix (.o residual-mode: "bad") Gemma4Profile.)))
    (cf-assert-false! "bad-am" (gemma-profile-spec-coherent? (.mix (.o attention-mode: "bad") Gemma4Profile.)))
    (cf-assert-false! "bad-fm" (gemma-profile-spec-coherent? (.mix (.o ffn-mode: "bad") Gemma4Profile.)))
    (cf-assert-false! "bad-esm" (gemma-profile-spec-coherent? (.mix (.o embed-scale-mode: "none") Gemma4Profile.)))
    (cf-assert-false! "bad-tie" (gemma-profile-spec-coherent? (.mix (.o tie-lm-head: #f) Gemma4Profile.)))
    (cf-assert-false! "bad-spm" (gemma-profile-spec-coherent? (.mix (.o spm-clean: #f) Gemma4Profile.)))
    (cf-assert-false! "neg-softcap" (gemma-profile-spec-coherent? (.mix (.o default-softcap: -0.1) Gemma4Profile.)))
    (cf-assert-false! "inf-softcap" (gemma-profile-spec-coherent? (.mix (.o default-softcap: +inf.0) Gemma4Profile.)))
    (cf-assert-false! "bad-ct" (gemma-profile-spec-coherent? (.mix (.o chat-template: "bad") Gemma4Profile.)))
    (cf-assert-false! "neg-eos" (gemma-profile-spec-coherent? (.mix (.o eos-ids: '(-1)) Gemma4Profile.)))
    (cf-assert-false! "bad-tpl-tok" (gemma-profile-spec-coherent? (.mix (.o template-tokens: '("x")) Gemma4Profile.)))
    (cf-assert-false! "zero-hcs" (gemma-profile-spec-coherent? (.mix (.o hc-streams: 0) Gemma4Profile.)))
    (cf-assert-false! "zero-hcr" (gemma-profile-spec-coherent? (.mix (.o hc-low-rank: 0) Gemma4Profile.)))
    (cf-assert-false! "zero-nk" (gemma-profile-spec-coherent? (.mix (.o gdn-nk: 0) Gemma4Profile.)))
    (cf-assert-false! "zero-nv" (gemma-profile-spec-coherent? (.mix (.o gdn-nv: 0) Gemma4Profile.)))
    (cf-assert-false! "zero-dk" (gemma-profile-spec-coherent? (.mix (.o gdn-dk: 0) Gemma4Profile.)))
    (cf-assert-false! "indivisible-gdn" (gemma-profile-spec-coherent? (.mix (.o gdn-nk: 16 gdn-nv: 25) Gemma4Profile.)))

    ;; Gemma4ProfileProtoType extra checks
    (cf-assert-false! "g4-bad-arch" (element? Gemma4ProfileProtoType (.mix (.o arch: "gemma3") Gemma4Profile.)))
    (cf-assert-false! "g4-bad-am" (element? Gemma4ProfileProtoType (.mix (.o attention-mode: "gqa") Gemma4Profile.)))
    (cf-assert-false! "g4-bad-ct" (element? Gemma4ProfileProtoType (.mix (.o chat-template: "chatml") Gemma4Profile.)))
    (cf-assert-false! "g4-empty-eos" (element? Gemma4ProfileProtoType (.mix (.o eos-ids: '()) Gemma4Profile.))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((sym (%profile-sym-for-idx (fxmodulo (fx+ tid iter) 2)))
           (geo (gemma-canonical-geometry-lookup sym))
           (nl  (car geo)))
      (cf-assert-true! "w-geo" (list? geo))
      (cf-assert-eq! "w-layer-sum"
        (fx+ (gemma-global-layer-count nl 6) (gemma-sliding-layer-count nl 6)) nl)
      (cf-assert-true! "w-g4" (element? Gemma4ProfileProtoType Gemma4Profile.))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nl  (cf-jint (cf-jref final-st "nLayers")))
           (ge  (cf-jint (cf-jref final-st "globalEvery")))
           (tie (cf-jbool (cf-jref final-st "tieLmHead")))
           (spm (cf-jbool (cf-jref final-st "spmClean")))
           (nk  (cf-jint (cf-jref final-st "gdnNk")))
           (nv  (cf-jint (cf-jref final-st "gdnNv")))
           (bad-prof (.mix (.o tie-lm-head: tie spm-clean: spm gdn-nk: nk gdn-nv: nv) Gemma4Profile.)))
      (cf-assert-false! "attack-bad-profile" (gemma-profile-spec-coherent? bad-prof))
      (cf-assert-false! "attack-bad-gemma4" (element? Gemma4ProfileProtoType bad-prof))
      (cf-assert-true! "attack-bad-sched-throws"
        (cf-rejects-error? (lambda () (gemma-global-layer-count nl ge)))))))

(def (main . args)
  (conformance-funflow-main! ModelsGemmaTypesAndProfileSpec. args))
