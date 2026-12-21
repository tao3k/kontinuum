;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT & Red-Team Verification for Batch 5
;;; (`InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean`):
;;;   - Headroom-dominant In-RAM MoE `Q4GpuWeightArena` admission (strictly 0-byte Over-RAM)
;;;   - Phase-1 synchronous arena pack gate for dense & In-RAM MoE only
;;;   - `Std.Protocols` `DecodingAlgorithmContract` & `Std.Decoding` POO features
;;;     (`+bpat-governor`, `+dflash`, `+eagle3`, `+eagle4`, `+jacobi`)
;;;   - `Kernel.TilePipeline` `+dflash-ast`/`+eagle-ast` & `Runtime.EpistemicCollapse`
;;;     `+dflash-runtime`/`+eagle-runtime` layer-pure composition

(import :std/test
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/features/bpat-governor/objects
        :tao3k/kontinuum/std/decoding/features/dflash/objects
        :tao3k/kontinuum/std/decoding/features/eagle3/objects
        :tao3k/kontinuum/std/decoding/features/eagle4/objects
        :tao3k/kontinuum/std/decoding/features/jacobi/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/eagle-ast/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/dflash-runtime/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/eagle-runtime/objects
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-slot-orchestrator
                 full-rt-slot-phase1-allow-sync-pack?))

(export inram-headroom-q4-arena-and-std-decoding-purity-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))

(def inram-headroom-q4-arena-and-std-decoding-purity-pbt-test
  (test-suite "In-RAM Headroom Q4Gpu Arena & Std.Decoding Layer Purity PBT"

    (test-case "Headroom-dominant In-RAM MoE Q4GpuWeightArena admission & Over-RAM 0-byte isolation"
      ;; Positive live silicon witness: 883 MiB Q4_0 MoE, 17347 MiB free RAM, prs=0, idle swap=12500 MiB
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #t #f #t 0 17347 883 4096 12500 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #t)
      ;; Negative witness 1 (Over-RAM 35B/120B): ALWAYS rejected -> 0 extra bytes
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #f #f #t 0 32768 883 4096 0 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      ;; Negative witness 2: insufficient 2*flr headroom when swap >= 12288 -> rejected
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #t #f #t 0 6000 883 4096 12500 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      ;; Negative witness 3: extreme swap >= 2*swm -> rejected even at 28 GiB avail
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #t #f #t 0 28000 883 4096 24576 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      ;; Negative witness 4: non-zero pressure or active turns -> rejected
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #t #f #t 0 17347 883 4096 0 1 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      (check (q4gpu-arena-moe-inram-headroom-admissible?
               #t #t #f #t 1 17347 883 4096 0 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      ;; 200-trial randomized PBT
      (let lp ((i 0) (st 99137))
        (when (fx< i 200)
          (let* ((s1 (%lcg st)) (hm?   (fx= (fxmodulo s1 2) 0))
                 (s2 (%lcg s1)) (ir?   (fx= (fxmodulo s2 2) 0))
                 (s3 (%lcg s2)) (att?  (fx= (fxmodulo s3 4) 0))
                 (s4 (%lcg s3)) (trns  (fxmodulo s4 3))
                 (s5 (%lcg s4)) (avail (fxmodulo s5 32768))
                 (s6 (%lcg s5)) (est   (fxmodulo s6 3000))
                 (s7 (%lcg s6)) (prs   (fxmodulo s7 3))
                 (s8 (%lcg s7)) (swu   (fxmodulo s8 30000))
                 (ok (q4gpu-arena-moe-inram-headroom-admissible?
                       hm? ir? att? #t trns avail est 4096 swu prs 12288 2048)))
            (when (not ir?) (check ok => #f))
            (when ok
              (check hm? => #t)
              (check ir? => #t)
              (check att? => #f)
              (check trns => 0)
              (check prs => 0)
              (check (fx> est 0) => #t)
              (check (fx<= est 2048) => #t)
              (check (fx>= avail (fx+ est 4096)) => #t)
              (check (fx< swu 24576) => #t))
            (lp (fx+ i 1) s8)))))

    (test-case "Phase-1 sync pack gate admits dense & In-RAM MoE only when quiescent"
      (check (full-rt-slot-phase1-allow-sync-pack? #f #f 0) => #t)
      (check (full-rt-slot-phase1-allow-sync-pack? #t #t 0) => #t)
      (check (full-rt-slot-phase1-allow-sync-pack? #t #f 0) => #f)
      (check (full-rt-slot-phase1-allow-sync-pack? #t #t 1) => #f)
      (check (full-rt-slot-phase1-allow-sync-pack? #f #f 1) => #f))

    (test-case "Std.Decoding POO contract, EAGLE-3/4 adaptive width, and quantum-fill witness"
      (let ((specs (canonical-std-decoding-specs)))
        (check (length specs) => 5)
        (for-each
          (lambda (sp)
            (check (decoding-algorithm-spec-valid? sp) => #t)
            (check (.@ sp owner-plane) => 'std)
            (check (.@ sp lossless-exact?) => #t)
            (check (.@ sp zero-ffi?) => #t))
          specs))
      ;; EAGLE-4 extends EAGLE-3 via open-recursive POO inheritance
      (check (.@ Eagle3DecodingProto. max-draft-width) => 16)
      (check (.@ Eagle4DecodingProto. max-draft-width) => 32)
      (check (.@ Eagle4DecodingProto. tap-layer-count) => 3)
      ;; Zero-regret B=1 fallback & hw-cap bounding
      (check (eagle-adaptive-tree-width 1350 1400 8 32 16) => 1)
      (check (eagle-adaptive-tree-width 1400 1400 8 32 16) => 1)
      (check (eagle-adaptive-tree-width 1850 1400 16 32 8) => 8)
      (check (eagle-adaptive-tree-width 1850 1400 4 32 8) => 4)
      ;; Silicon quantum-fill unlock witness (Q4GpuWeightArena vs unpacked)
      (check (decoding-ratio-bps 46300 40510) => 11429)
      (check (decoding-quantum-step-4-to-8-admitted? 40510 46300) => #t)
      (check (decoding-ratio-bps 60000 50300) => 11928)
      (check (decoding-quantum-step-4-to-8-admitted? 50300 60000) => #f))

    (test-case "Kernel +dflash-ast/+eagle-ast and Runtime +dflash-runtime/+eagle-runtime POO wiring"
      (check (object? TilePipelineDflashAstExports) => #t)
      (check (object? TilePipelineEagleAstExports) => #t)
      (check (object? dflash-runtime-feature) => #t)
      (check (object? eagle-runtime-feature) => #t)
      (check (.@ dflash-runtime-feature DflashDecodingProto.) => DflashDecodingProto.)
      (check (.@ eagle-runtime-feature Eagle4DecodingProto.) => Eagle4DecodingProto.)
      (check (procedure? (.@ TilePipelineDflashAstExports emit-real-ckpt-ast)) => #t)
      (check (procedure? (.@ TilePipelineEagleAstExports emit-draft-ast)) => #t))))
