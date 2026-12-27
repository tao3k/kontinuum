;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Tier-1 `Std.Decoding` Feature Pack for RFC-0014:
;;; Multi-Rate Dynamic Concept Manifold & Exact `0-ULP` Vocabulary Quotient
;;; (`std/decoding/features/concept-quotient/objects.ss`).
;;;
;;; Strictly ZERO ASCII digits in exported symbols, ZERO upward imports, ZERO C/FFI.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "../../types.ss"
        "../../rules.ss"
        "../../funcs.ss"
        "../../syntax.ss")

(export
  concept-span-skip-admissible?
  concept-span-skip-admissible?/explain
  concept-span-skip-admissible?/meta
  vocab-quotient-shortlist-size
  vocab-quotient-shortlist-size/cfg
  vocab-quotient-shortlist-size/meta
  maxwell-demon-hot-admissible?
  maxwell-demon-hot-admissible?/explain
  maxwell-demon-hot-admissible?/meta
  ConceptQuotientRulePack.
  ConceptQuotientDecodingProto.
  std-decoding-concept-quotient-feature
  EnableStdDecodingConceptQuotient)

(declare (block) (standard-bindings) (extended-bindings))

;; `MCM-1` vs `MCM-F2a`: Deterministic DFA zero-conditional-entropy span coalescing gate.
(decoding-gate-chain concept-span-skip-admissible?
  authority:  'concept-manifold-dfa
  invariants: '(zero-conditional-entropy dfa-unique-continuation lossless-zero-ulp)
  inputs:     ((span-tokens : :fixnum)
               (dfa-unique? : :boolean)
               (cond-entropy-mbits : :fixnum))
  rules:
    (((fx< span-tokens 2)            => (reject span-too-short))
     ((not dfa-unique?)              => (reject dfa-not-unique))
     ((not (fx= cond-entropy-mbits 0)) => (reject nonzero-conditional-entropy))
     (else                           => (allow zero-entropy-span-coalesced))))

;; Adaptive on-chip hot concept shortlist size `|V_hot|` driven by vocabulary geometry
;; and live Shannon entropy (`clamp-fx` bounded inside `[min-hot..max-hot]`, zero hardcoding).
(decoding-law vocab-quotient-shortlist-size
  stage:      budget
  law:        'MultiRateConceptManifold.vocabQuotientShortlistSize
  invariants: '(bounded-shortlist monotone-in-entropy dram-dominant lossless-zero-ulp)
  sealed:     ((abs-min-hot 256)
               (abs-max-hot 32768))
  tunable:    ((base-hot-k  4096 (1024 16384) tokens)
               (high-h-hot  8192 (2048 24576) tokens)
               (entropy-hi  2500 (1000 5000)  mbits))
  inputs:     ((vocab-size : :fixnum)
               (live-entropy-mbits : :fixnum))
  output:     :fixnum
  body:
    (let* ((cap    (fxmin abs-max-hot (fxmax abs-min-hot vocab-size)))
           (target (lerp-monotone-fx live-entropy-mbits 0 entropy-hi base-hot-k high-h-hot)))
      (clamp-fx target abs-min-hot cap)))

;; `MCM-2a` vs `MCM-F2b`: Maxwell's Demon cold-tail upper-bound argmax certification gate.
(decoding-gate-chain maxwell-demon-hot-admissible?
  authority:  'vocab-quotient-maxwell-demon
  invariants: '(cauchy-schwarz-outward-bound fail-closed-cold-escape lossless-zero-ulp)
  inputs:     ((envelope-valid? : :boolean)
               (cold-tail-upper-milli : :fixnum)
               (best-hot-logit-milli : :fixnum))
  rules:
    (((not envelope-valid?) => (reject uncertified-cold-envelope))
     ((fx>= cold-tail-upper-milli best-hot-logit-milli) => (reject cold-tail-may-beat-hot))
     (else => (allow maxwell-demon-hot-certified))))

(decoding-rule-pack ConceptQuotientRulePack.
  pack-id:  'concept-quotient
  laws:     (vocab-quotient-shortlist-size/meta)
  gates:    (concept-span-skip-admissible?/meta maxwell-demon-hot-admissible?/meta)
  arbiters: ())

(.def (ConceptQuotientDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:        'concept-quotient
  paper-family:        'multi-rate-concept-manifold
  owner-plane:         'std
  verification-mode:   'vocab-quotient-verify
  lossless-exact?:     #t
  zero-ffi?:           #t
  max-draft-width:     16
  span-skip-admit?:    concept-span-skip-admissible?
  shortlist-size:      vocab-quotient-shortlist-size
  maxwell-hot-admit?:  maxwell-demon-hot-admissible?
  rule-pack:           ConceptQuotientRulePack.
  tunable-schema:      (decoding-rule-pack-tunable-schema ConceptQuotientRulePack.))

(validate-decoding-algorithm! ConceptQuotientDecodingProto.)

(def %cq-proto ConceptQuotientDecodingProto.)
(def %cq-span-skip? concept-span-skip-admissible?)
(def %cq-shortlist-size vocab-quotient-shortlist-size)
(def %cq-maxwell-hot? maxwell-demon-hot-admissible?)

(.def std-decoding-concept-quotient-feature
  feature: 'std-decoding-concept-quotient
  implementation: 'multi-rate-concept-manifold-and-vocab-quotient-spec
  (ConceptQuotientDecodingProto. := %cq-proto)
  (concept-span-skip-admissible? := %cq-span-skip?)
  (vocab-quotient-shortlist-size := %cq-shortlist-size)
  (maxwell-demon-hot-admissible? := %cq-maxwell-hot?)
  (rule-pack := (.@ %cq-proto rule-pack))
  (tunable-schema := (.@ %cq-proto tunable-schema)))

(def (EnableStdDecodingConceptQuotient (inherited :~ object?))
  (.o (:: self inherited)
      (concept-quotient := std-decoding-concept-quotient-feature)))
