# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Declarative True-SMP & Scope-Driven Formal Verification Framework powered by
# `tao3k/agentic-ai-lab/modules/funflow/durable-dag` (`dev/verify-formal-funflow.ss`):
#   1. Atomic single-unit verifiers (parallel across mutants/sims + watchdog + CAS):
#        just verify-quint-spec <feature|path.qnt>
#        just verify-lean-suite <Suite|path.lean>
#        just verify-cbmc-harness <harness|path/harness.c>
#   2. Scoped developer gates (auto-select touched proofs & C11 CBMC dependents):
#        just verify-formal-changed [base=HEAD]
#        just verify-formal-scope <targets...>
#        just list-formal
#   3. Full auto-discovered CI gates (FunFlow DAG + True-SMP -:pN + per-node watchdog):
#        just verify-quint | just verify-lean | just verify-cbmc | just verify-formal
#      Pass `--no-cache`, `--filter SUBSTR`, `--timeout S`, or `--workers N`.

formal_workers := env_var_or_default("KONTINUUM_FORMAL_WORKERS", GERBIL_BUILD_CORES)
quint_sim_steps := env_var_or_default("KONTINUUM_QUINT_STEPS", "25")
quint_sim_samples := env_var_or_default("KONTINUUM_QUINT_SAMPLES", "2000")

[private]
run-formal-funflow scope *args:
    @set -euo pipefail; \
    if [ -n "{{ smp_gerbil_bin }}" ] && [ -x "{{ smp_gerbil_bin }}/gxi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" \
        DYLD_FALLBACK_LIBRARY_PATH="{{ native_runtime_dir }}:{{ smp_gerbil_home }}/lib" \
        GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}:{{ justfile_directory() }}" \
        KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
        "{{ smp_gerbil_bin }}/gxi" "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" \
        dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    else \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" \
        KONTINUUM_QUINT_STEPS="{{ quint_sim_steps }}" KONTINUUM_QUINT_SAMPLES="{{ quint_sim_samples }}" \
        gxi {{ gerbil_runtime_opts }} \
        dev/verify-formal-funflow.ss --scope "{{ scope }}" --workers "{{ formal_workers }}" {{ args }}; \
    fi

# List all auto-discovered FunFlow formal nodes (Quint, Lean 4, CBMC) and CAS status.
[group('proofs')]
list-formal *args: (run-formal-funflow "all" "--list" args)

# Atomic: verify a single Quint feature directory or standalone .qnt file via FunFlow + SMP.
[group('proofs')]
verify-quint-spec spec *args:
    @set -euo pipefail; \
    raw="{{ spec }}"; raw="${raw%/}"; \
    stem=$(basename "$raw" .qnt); \
    stem="${stem%_adversarial}"; \
    just --justfile "{{ justfile() }}" run-formal-funflow quint --filter "/${stem}" {{ args }}; \
    echo "QUINT_SPEC_OK (spec=${stem})"

# Atomic: typecheck a single standalone zero-import Lean 4 suite via FunFlow + SMP.
[group('proofs')]
verify-lean-suite suite *args:
    @set -euo pipefail; \
    raw="{{ suite }}"; stem=$(basename "$raw" .lean); \
    just --justfile "{{ justfile() }}" run-formal-funflow lean --filter "lean/${stem}" {{ args }}; \
    echo "LEAN_SUITE_OK (suite=${stem} warning_as_error=true)"

# Check the dependent Lean modules and compare their projections with the Scheme VM cut.
[group('proofs')]
verify-continuation-choice-source:
    @python3 dev/proofs/check_continuation_choice_source.py

# Atomic: run a single CBMC C11 harness (baseline + all negative mutants in parallel) via FunFlow + SMP.
[group('proofs')]
verify-cbmc-harness harness *args:
    @set -euo pipefail; \
    raw="{{ harness }}"; raw="${raw%/}"; \
    if [ "$(basename "$raw")" = "harness.c" ]; then raw=$(dirname "$raw"); fi; \
    name=$(basename "$raw"); \
    just --justfile "{{ justfile() }}" run-formal-funflow cbmc --filter "cbmc/${name}/" {{ args }}; \
    echo "CBMC_HARNESS_OK (harness=${name})"

# Atomic: verify a declarative Interface-Mounted FunFlow Proof Unit (Quint + Lean + CBMC together) via SMP + CAS.
[group('proofs')]
verify-formal-unit unit *args:
    @set -euo pipefail; \
    just --justfile "{{ justfile() }}" run-formal-funflow all --unit "{{ unit }}" {{ args }}; \
    echo "FORMAL_UNIT_OK (unit={{ unit }})"

# Scoped: verify an explicit list of Quint specs, Lean 4 suites, and/or CBMC harnesses in parallel.
[group('proofs')]
verify-formal-scope +targets:
    @set -euo pipefail; \
    q_count=0; l_count=0; c_count=0; jobs_list=""; \
    for raw in {{ targets }}; do \
      t="${raw%/}"; matched=0; \
      if [ -f "$t" ]; then \
        case "$t" in \
          *.qnt) jobs_list="${jobs_list}verify-quint-spec:${t}"$'\n'; q_count=$((q_count + 1)); matched=1 ;; \
          *.lean) jobs_list="${jobs_list}verify-lean-suite:${t}"$'\n'; l_count=$((l_count + 1)); matched=1 ;; \
          */harness.c) jobs_list="${jobs_list}verify-cbmc-harness:${t}"$'\n'; c_count=$((c_count + 1)); matched=1 ;; \
        esac; \
      else \
        if [ -d "dev/proofs/quint/${t}" ] || ( [ -d "$t" ] && [[ "$t" == dev/proofs/quint/* ]] ); then \
          jobs_list="${jobs_list}verify-quint-spec:${t}"$'\n'; q_count=$((q_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/lean/${t}.lean" ] || [ -f "dev/proofs/lean/${t}" ]; then \
          jobs_list="${jobs_list}verify-lean-suite:${t}"$'\n'; l_count=$((l_count + 1)); matched=1; \
        fi; \
        if [ -f "dev/proofs/cbmc/${t}/harness.c" ] || [ -f "${t}/harness.c" ]; then \
          jobs_list="${jobs_list}verify-cbmc-harness:${t}"$'\n'; c_count=$((c_count + 1)); matched=1; \
        fi; \
      fi; \
      if [ "$matched" -eq 0 ]; then \
        echo "ERROR: Formal target not found across Quint/Lean/CBMC: ${raw} (run 'just list-formal')" >&2; exit 1; \
      fi; \
    done; \
    tmpd=$(mktemp -d /tmp/kont-formal-scope-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s' "$jobs_list" | sed '/^$/d' | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -uo pipefail; item="$1"; recipe="${item%%:*}"; target="${item#*:}"; \
      safe=$(echo "${recipe}_${target}" | tr "/ ." "___"); out="'"$tmpd"'/${safe}.log"; \
      just --justfile "{{ justfile() }}" "$recipe" "$target" >"$out" 2>&1; rc=$?; \
      cat "$out"; exit "$rc"' _; \
    echo "FORMAL_SCOPE_OK (quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Scoped (local dev): auto-detect and verify ONLY formal specs/proofs touched since `base` (parallel).
[group('proofs')]
verify-formal-changed base="HEAD":
    @set -euo pipefail; \
    changed=$( { git diff --name-only "{{ base }}" 2>/dev/null || true; git diff --cached --name-only 2>/dev/null || true; git ls-files --others --exclude-standard 2>/dev/null || true; } | sed '/^$/d' | sort -u ); \
    q_list=""; l_list=""; c_list=""; \
    while IFS= read -r f; do \
      [ -n "$f" ] || continue; \
      case "$f" in \
        dev/proofs/quint/transactional-plan-rollback/*.qnt) \
          bn=$(basename "$f"); \
          case "$bn" in \
            transactional_plan_rollback*.qnt) q_list="${q_list}"$'\n'"transactional-plan-rollback" ;; \
            *) if [ -f "$f" ] && grep -qE '^[[:space:]]*run[[:space:]]+' "$f"; then q_list="${q_list}"$'\n'"$f"; fi ;; \
          esac ;; \
        dev/proofs/quint/*/*|t/yanxu/Proofs.Quint/*/*) \
          feat=$(echo "$f" | cut -d/ -f4); \
          if [ -d "dev/proofs/quint/${feat}" ]; then q_list="${q_list}"$'\n'"${feat}"; fi ;; \
        dev/proofs/lean/*.lean) \
          if [ -f "$f" ] && ! grep -q '^import ' "$f"; then l_list="${l_list}"$'\n'"$(basename "$f" .lean)"; fi ;; \
        dev/proofs/cbmc/*/*) \
          hc=$(echo "$f" | cut -d/ -f4); \
          if [ -f "dev/proofs/cbmc/${hc}/harness.c" ]; then c_list="${c_list}"$'\n'"${hc}"; fi ;; \
        csrc/*.c|csrc/*.h|csrc/*/*.c|csrc/*/*.h|csrc/*/*/*.c|csrc/*/*/*.h) \
          bn=$(basename "$f"); \
          for h in dev/proofs/cbmc/*/harness.c; do \
            [ -f "$h" ] || continue; \
            if grep -qE "#include[[:space:]]+\"([^\"]*/)?${bn}\"" "$h"; then c_list="${c_list}"$'\n'"$(basename "$(dirname "$h")")"; fi; \
          done ;; \
      esac; \
    done <<< "$changed"; \
    q_uniq=$(printf '%s\n' "$q_list" | sed '/^$/d' | sort -u); \
    l_uniq=$(printf '%s\n' "$l_list" | sed '/^$/d' | sort -u); \
    c_uniq=$(printf '%s\n' "$c_list" | sed '/^$/d' | sort -u); \
    if [ -z "$q_uniq" ] && [ -z "$l_uniq" ] && [ -z "$c_uniq" ]; then \
      echo "FORMAL_CHANGED_NONE (base={{ base }}; no touched Quint/Lean/CBMC targets)"; exit 0; \
    fi; \
    jobs_list=""; q_count=0; l_count=0; c_count=0; \
    while IFS= read -r q; do [ -n "$q" ] || continue; jobs_list="${jobs_list}verify-quint-spec:${q}"$'\n'; q_count=$((q_count + 1)); done <<< "$q_uniq"; \
    while IFS= read -r l; do [ -n "$l" ] || continue; jobs_list="${jobs_list}verify-lean-suite:${l}"$'\n'; l_count=$((l_count + 1)); done <<< "$l_uniq"; \
    while IFS= read -r c; do [ -n "$c" ] || continue; jobs_list="${jobs_list}verify-cbmc-harness:${c}"$'\n'; c_count=$((c_count + 1)); done <<< "$c_uniq"; \
    tmpd=$(mktemp -d /tmp/kont-formal-changed-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s' "$jobs_list" | sed '/^$/d' | xargs -P "{{ formal_workers }}" -n 1 bash -c ' \
      set -uo pipefail; item="$1"; recipe="${item%%:*}"; target="${item#*:}"; \
      safe=$(echo "${recipe}_${target}" | tr "/ ." "___"); out="'"$tmpd"'/${safe}.log"; \
      just --justfile "{{ justfile() }}" "$recipe" "$target" >"$out" 2>&1; rc=$?; \
      cat "$out"; exit "$rc"' _; \
    echo "FORMAL_CHANGED_OK (base={{ base }} quint=${q_count} lean=${l_count} cbmc=${c_count})"

# Full CI gate: verify ALL Quint models + adversarial mutant suites via FunFlow + SMP.
[group('proofs')]
verify-quint *args: (run-formal-funflow "quint" args)

# Full CI gate: verify ALL standalone zero-import Lean 4 proof suites via FunFlow + SMP.
[group('proofs')]
verify-lean *args: (run-formal-funflow "lean" args)

# Full CI gate: verify ALL CBMC bit-accurate C11 & PSO harnesses + negative mutants via FunFlow + SMP.
[group('proofs')]
verify-cbmc *args: (run-formal-funflow "cbmc" args)

# Full CI gate: complete declarative FunFlow + True-SMP formal verification gate (Quint + Lean 4 + CBMC).
[group('proofs')]
verify-formal *args: (run-formal-funflow "all" args)

# List research ideas, or resolve the current stage by running one idea's evidence.
[group('proofs')]
paper id="":
    @GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" KONTINUUM_PAPER={{quote(id)}} gxi {{ gerbil_runtime_opts }} -e '(import :clan/poo/object "./init.ss") (display ((.get (.get Dev paper) report) (getenv "KONTINUUM_PAPER")))'

[group('proofs')]
verify-lean-poo-cancel lean_poo_dir:
    cd "{{lean_poo_dir}}" && lake env lean "{{justfile_directory()}}/dev/proofs/lean/GraphCancelCustody.lean"

[group('proofs')]
verify-lean-poo-service lean_poo_dir:
    cd "{{lean_poo_dir}}" && lake env lean "{{justfile_directory()}}/dev/proofs/lean/PrefillService.lean"

[group('proofs')]
verify-graph-kv-slot-edit lean_poo_dir ascent_dir gambit_smp_dir="":
    #!/usr/bin/env bash
    set -euo pipefail
    sources="{{justfile_directory()}}/dev/proofs/lean"
    choice_lib="$(cd "{{ascent_dir}}/packages/proofs/lean/.lake/build/lib/lean" && pwd)"
    smp_models=""
    if [[ -n "{{gambit_smp_dir}}" ]]; then
      smp_root="$(cd "{{gambit_smp_dir}}" && pwd)"
      smp_models="$smp_root/dev/refactoring/modern-c/models"
    fi
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    cd "{{lean_poo_dir}}"
    export LEAN_PATH="$artifacts:$choice_lib${LEAN_PATH:+:$LEAN_PATH}"
    for module in C4ContextPrefix InheritedGraphQuery GraphKvSlotEdit GraphKvDonorChoice GraphKvLayerRepair ClauseSuffixRejoin; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/AscentParentRank.lean"
    lake env lean "$sources/LineagePrefixGeometry.lean"
    quint typecheck "$sources/../quint/transactional-plan-rollback/ascent_parent_rank.qnt"
    quint test --backend=typescript --max-samples=1 "$sources/../quint/transactional-plan-rollback/ascent_parent_rank.qnt"
    quint typecheck "$sources/../quint/async-metal-pipeline/lineage_prefix_geometry.qnt"
    quint test --backend=typescript --max-samples=1 "$sources/../quint/async-metal-pipeline/lineage_prefix_geometry.qnt"
    lake env lean --root="$sources" -o "$artifacts/StructuralContextReads.olean" "$sources/StructuralContextReads.lean"
    lake env lean --root="$sources" -o "$artifacts/SharedOrgSubtreeMove.olean" "$sources/SharedOrgSubtreeMove.lean"
    lake env lean --root="$sources" -o "$artifacts/SharedOrgDocumentOrder.olean" "$sources/SharedOrgDocumentOrder.lean"
    lake env lean --root="$sources" -o "$artifacts/AgentTopologyRetention.olean" "$sources/AgentTopologyRetention.lean"
    lake env lean --root="$sources" -o "$artifacts/ContinuationRetentionChoice.olean" "$sources/ContinuationRetentionChoice.lean"
    lake env lean --root="$sources" -o "$artifacts/OrgEditRetentionFrontier.olean" "$sources/OrgEditRetentionFrontier.lean"
    lake env lean --root="$sources" -o "$artifacts/OrgFrontierRegistration.olean" "$sources/OrgFrontierRegistration.lean"
    if [[ -n "$smp_models" ]]; then
      for module in FiberUnifiedWaiterKernelRefinement GerbilFiberBridgeRefinement; do
        lake env lean --root="$smp_models/lean4" -o "$artifacts/$module.olean" "$smp_models/lean4/$module.lean"
      done
      lake env lean "$sources/TimerKvFirstRead.lean"
      quint_src="{{justfile_directory()}}/dev/proofs/quint/transactional-plan-rollback"
      cp "$quint_src"/{timer_park_transfer,timer_kv_first_read,org_frontier_registration}.qnt "$artifacts/"
      cp "$quint_src"/{taken_one_shot,home_entry_read}.qnt "$artifacts/"
      cp "$quint_src/home_read_receipt.qnt" "$artifacts/"
      cp "$quint_src"/../async-metal-pipeline/{metal_receipt_custody,pool_issuer_restart}.qnt "$artifacts/"
      cp "$smp_models/quint"/{fiber_unified_waiter_kernel_smp,gerbil_fiber_bridge_smp}.qnt "$artifacts/"
      cp "$smp_root/verification/srfi226-formal/quint/srfi226_lockfree_oneshot_smp.qnt" "$artifacts/"
      quint typecheck "$artifacts/home_entry_read.qnt"
      quint test --backend=typescript --max-samples=1 "$artifacts/timer_kv_first_read.qnt"
      quint test --backend=typescript --max-samples=1 "$artifacts/timer_park_transfer.qnt"
      quint test --backend=typescript --max-samples=1 "$artifacts/taken_one_shot.qnt"
      quint test --backend=typescript --max-samples=1 "$artifacts/home_entry_read.qnt"
      quint typecheck "$artifacts/home_read_receipt.qnt"
      quint test --backend=typescript --max-samples=1 --match 'EscrowTest' "$artifacts/home_read_receipt.qnt"
    fi
    lake env lean "$sources/AgentTopologyBatchRetention.lean"
    lake env lean "$sources/GraphKvChoiceRelations.lean"
    lake env lean "$sources/GraphKvRegionReuse.lean"

[group('proofs')]
verify-lean-poo-engine lean_poo_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    sources="{{justfile_directory()}}/dev/proofs/lean"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    cd "{{lean_poo_dir}}"
    lake env lean "$sources/HostDeviceOverlap.lean"
    for module in PlanStartup RopeScatter StructuredBatchService LineageAttention MetalRowOrder; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    lake env lean --root="$sources" -o "$artifacts/ActorServiceClock.olean" "$sources/ActorServiceClock.lean"
    lake env lean --root="$sources" -o "$artifacts/TokenPieceMask.olean" "$sources/TokenPieceMask.lean"
    lake env lean --root="$sources" -o "$artifacts/SharedSyntaxMask.olean" "$sources/SharedSyntaxMask.lean"
    lake env lean "$sources/SelectedDecode.lean"
    lake env lean "$sources/PeerPrefixRetirement.lean"
    lake env lean "$sources/ActorPermitCalendar.lean"
    lake env lean --root="$sources" -o "$artifacts/TokenizerByteView.olean" "$sources/TokenizerByteView.lean"
    lake env lean --root="$sources" -o "$artifacts/MaskShardPublication.olean" "$sources/MaskShardPublication.lean"
    lake env lean --root="$sources" -o "$artifacts/DenseMaskHandoff.olean" "$sources/DenseMaskHandoff.lean"
    lake env lean --root="$sources" -o "$artifacts/DirectMaskReservation.olean" "$sources/DirectMaskReservation.lean"
    lake env lean --root="$sources" -o "$artifacts/MaskWorkerCrew.olean" "$sources/MaskWorkerCrew.lean"
    lake env lean --root="$sources" -o "$artifacts/TreeMaskPlan.olean" "$sources/TreeMaskPlan.lean"
    lake env lean --root="$sources" -o "$artifacts/TreeMaskService.olean" "$sources/TreeMaskService.lean"
    lake env lean "$sources/SparseSlotRepair.lean"
    lake env lean --root="$sources" -o "$artifacts/StructuredStreamRenewal.olean" "$sources/StructuredStreamRenewal.lean"
    lake env lean "$sources/FifoHeadObservation.lean"
    lake env lean --root="$sources" -o "$artifacts/EngineRefinement.olean" "$sources/EngineRefinement.lean"
    lake env lean "$sources/NativePlanHandoff.lean"
    for module in C4ContextPrefix InheritedGraphQuery; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/GraphKvSlotEdit.lean"
    lake env lean --root="$sources" -o "$artifacts/HybridCheckpoint.olean" "$sources/HybridCheckpoint.lean"
    lake env lean "$sources/PackedRecovery.lean"
    lake env lean --root="$sources" -o "$artifacts/RankedPrompt.olean" "$sources/RankedPrompt.lean"
    lake env lean --root="$sources" -o "$artifacts/PromptAdmission.olean" "$sources/PromptAdmission.lean"
    lake env lean --root="$sources" -o "$artifacts/DecodeFeedback.olean" "$sources/DecodeFeedback.lean"
    lake env lean --root="$sources" -o "$artifacts/CutRecovery.olean" "$sources/CutRecovery.lean"
    lake env lean --root="$sources" -o "$artifacts/ReplayAdmission.olean" "$sources/ReplayAdmission.lean"
    lake env lean "$sources/ReservedHead.lean"
    lake env lean --root="$sources" -o "$artifacts/CausalChunk.olean" "$sources/CausalChunk.lean"
    lake env lean "$sources/FlashRowPacking.lean"
    lake env lean "$sources/MixedResult.lean"
    for module in BranchSampling MaskedHeadLowering SampledHeadLowering ContinuationTreeContract; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/SampledFamilyDraw.lean"
    lake env lean "$sources/QuantizedWeightView.lean"
    lake env lean --root="$sources" -o "$artifacts/GreedyScoreReturn.olean" "$sources/GreedyScoreReturn.lean"
    lake env lean "$sources/TerminalFamily.lean"
    lake env lean --root="$sources" -o "$artifacts/RankedHeadReceipt.olean" "$sources/RankedHeadReceipt.lean"
    lake env lean "$sources/GuardedHeadCells.lean"
    lake env lean --root="$sources" -o "$artifacts/ProducerSlice.olean" "$sources/ProducerSlice.lean"
    lake env lean --root="$sources" -o "$artifacts/HiddenScratch.olean" "$sources/HiddenScratch.lean"
    lake env lean "$sources/EncodedProjection.lean"
    lake env lean "$sources/ForcedDecodeSpan.lean"

# Check the observation verdict, since herd7 can return zero after a skipped test.
[group('proofs')]
verify-mask-publication herd="herd7":
    #!/usr/bin/env bash
    set -euo pipefail
    for name in MaskShardRelease MaskShardRelaxedProducer MaskShardRelaxedScan MaskSubmitHandoff MaskSubmitRelaxedHandoff; do
      expected=Sometimes
      if [[ "$name" == MaskShardRelease || "$name" == MaskSubmitHandoff ]]; then expected=Never; fi
      {{quote(herd)}} -model c11_orig.cat "dev/proofs/litmus/mask-publication/$name.litmus" | awk -v name="$name" -v expected="$expected" '
        $1 == "Observation" {
          print
          seen++
          if ($2 != name || $3 != expected || $5+0 <= 0 || (expected == "Never" ? $4 != 0 : $4+0 <= 0)) exit 1
        }
        END { if (seen != 1) exit 1 }'
    done

# Check the native row convention against Theorem 18 from the supplied Step C checkout.
[group('proofs')]
verify-speculative-return step_c_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    source_dir="$(cd {{quote(step_c_dir)}}/dev/proofs/lean && pwd)"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    lean --root="$source_dir" -o "$artifacts/ContinuationKV.olean" "$source_dir/ContinuationKV.lean"
    LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}" lean "{{justfile_directory()}}/dev/proofs/lean/SpeculativeReturn.lean"
    sources="{{justfile_directory()}}/dev/proofs/lean"
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    lean --root="$sources" -o "$artifacts/TreeMaskPlan.olean" "$sources/TreeMaskPlan.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeTreeBudget.olean" "$sources/SpeculativeTreeBudget.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeTreePages.olean" "$sources/SpeculativeTreePages.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeWinnerPage.olean" "$sources/SpeculativeWinnerPage.lean"
    lean "$sources/FlashTileVersions.lean"

# Compile the supplying Gambit models and the engine bridge with one Lean toolchain.
[group('proofs')]
verify-gambit-actor-handoff gambit_smp_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    models="$(cd "{{gambit_smp_dir}}/dev/refactoring/modern-c/models" && pwd)"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    sources=(
      lean/FiberChannelCloseAndCrossSchedWakeRefinement
      lean/QuiescenceRootGuardFusedSwitchRefinement
      lean/ParallelWorkStealingForkJoinRefinement
      lean/VMResizeTransaction
      lean/Srfi230AtomicPairCasAndOrderRefinement
      lean/Slice3B2AtomicsChaseLevRefinement
      lean/TicketCapabilityAst
      lean/TicketIdentityAlgebra
      lean/FiberChannelDekkerCrossSchedNurseryRefinement
      lean/ComposableAndEffectResumeDynwindBarrierRefinement
      lean/EffectUnwindAndMultishotFreezeRefinement
      lean/Srfi226LockFreeOneShotRefinement
      lean4/FiberNurseryFinallyUnwindAndCloseAbaRefinement
      lean4/TwoPhaseWindingGuardAndGenFaultRefinement
      lean4/NurseryCasCloseContinuableFinallyAndParkerSeqRefinement
      lean4/FiberTimerCompactOneshotTimeoutRefinement
      lean4/FiberUnifiedWaiterKernelRefinement
      lean4/ModalCapabilityRegionAndLifoResumeRefinement
      lean4/ParallelEffectsAndDynamicThreadsRefinement
      lean4/ScopeMatchedTailElisionAndFiberCtxRefinement
    )
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    srfi_models="$models/lean4"
    if [[ -d "{{gambit_smp_dir}}/verification/srfi226-formal" ]]; then
      srfi_models="{{gambit_smp_dir}}/verification/srfi226-formal/lean4"
    fi
    barrier=Srfi226BarrierFullExtentAndOneshotPrecheckRefinement
    lean --root="$srfi_models" -o "$artifacts/$barrier.olean" "$srfi_models/$barrier.lean"
    for source in "${sources[@]}"; do
      lean --root="$models/${source%/*}" -o "$artifacts/${source##*/}.olean" "$models/$source.lean"
    done
    engine="{{justfile_directory()}}/dev/proofs/lean"
    lean --root="$engine" -o "$artifacts/GambitActorHandoff.olean" "$engine/GambitActorHandoff.lean"
    lean --root="$engine" -o "$artifacts/ContinuationRegionDemand.olean" "$engine/ContinuationRegionDemand.lean"
    lean --root="$engine" -o "$artifacts/PhaseShardAdmission.olean" "$engine/PhaseShardAdmission.lean"
    lean --root="$engine" -o "$artifacts/ShardTicketPublication.olean" "$engine/ShardTicketPublication.lean"
    lean --root="$engine" -o "$artifacts/PoolIssuerRestart.olean" "$engine/PoolIssuerRestart.lean"
    lean --root="$engine" -o "$artifacts/MetalReceiptCustody.olean" "$engine/MetalReceiptCustody.lean"
    lean --root="$engine" -o "$artifacts/PoolRetirementProgress.olean" "$engine/PoolRetirementProgress.lean"
    lean --root="$engine" -o "$artifacts/OrderedPoolRetirement.olean" "$engine/OrderedPoolRetirement.lean"
    lean --root="$engine" -o "$artifacts/TwoQueueReceiptMerge.olean" "$engine/TwoQueueReceiptMerge.lean"
    lean --root="$engine" -o "$artifacts/PoolAdmissionWake.olean" "$engine/PoolAdmissionWake.lean"
    lean "$engine/PoolRetirementBatch.lean"
    lean --root="$engine" -o "$artifacts/SharedPrefixLifetime.olean" "$engine/SharedPrefixLifetime.lean"
    lean --root="$engine" -o "$artifacts/SegmentedDevicePageTable.olean" "$engine/SegmentedDevicePageTable.lean"
    lean --root="$engine" -o "$artifacts/PackedRowPublication.olean" "$engine/PackedRowPublication.lean"
    lean --root="$engine" -o "$artifacts/CowDispatchJoin.olean" "$engine/CowDispatchJoin.lean"
    lean --root="$engine" -o "$artifacts/DescendantCowJoin.olean" "$engine/DescendantCowJoin.lean"
    lean --root="$engine" -o "$artifacts/SealedCowOutbox.olean" "$engine/SealedCowOutbox.lean"
    lean --root="$engine" -o "$artifacts/CowSealDiscovery.olean" "$engine/CowSealDiscovery.lean"
    lean --root="$engine" -o "$artifacts/CowJoinPark.olean" "$engine/CowJoinPark.lean"
    lean --root="$engine" -o "$artifacts/CowWakeHelp.olean" "$engine/CowWakeHelp.lean"
    lean --root="$engine" -o "$artifacts/CowTimerInbox.olean" "$engine/CowTimerInbox.lean"
    lean --root="$engine" -o "$artifacts/CowTimerCasInbox.olean" "$engine/CowTimerCasInbox.lean"
    lean --root="$engine" -o "$artifacts/CowTimerWatch.olean" "$engine/CowTimerWatch.lean"
    lean --root="$engine" -o "$artifacts/TimeoutHomeTakeover.olean" "$engine/TimeoutHomeTakeover.lean"
    lean --root="$engine" -o "$artifacts/TimerParkTransfer.olean" "$engine/TimerParkTransfer.lean"
    lean --root="$engine" -o "$artifacts/TakenOneShot.olean" "$engine/TakenOneShot.lean"
    lean --root="$engine" -o "$artifacts/HomeEntryRead.olean" "$engine/HomeEntryRead.lean"
    lean "$engine/HomeReadReceipt.lean"
    lean --root="$engine" -o "$artifacts/CowWatchAdmission.olean" "$engine/CowWatchAdmission.lean"
    lean "$engine/CowWatchCancellation.lean"


[group('proofs')]
verify-weight-window-lean:
    lean -DwarningAsError=true dev/proofs/lean/ActiveWeightProbe.lean
    lean -DwarningAsError=true dev/proofs/lean/StrictGateUpFusion.lean

[group('proofs')]
verify-capability-sharing:
    #!/usr/bin/env bash
    set -euo pipefail
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    sources=dev/proofs/lean
    lean --root="$sources" -o "$artifacts/ClauseSuffixRejoin.olean" "$sources/ClauseSuffixRejoin.lean"
    LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}" lean -DwarningAsError=true "$sources/CapabilitySharing.lean"
    for example in PublicationExamples SearchExamples VersionExamples RemoteExamples; do
      sysml -strict -no-record-cache -validate -calc "CapabilitySharing::${example}()" project.sysml dev/sysml > "$artifacts/$example.log" || { cat "$artifacts/$example.log"; exit 1; }
      grep -Eq '^  = true$' "$artifacts/$example.log" || { cat "$artifacts/$example.log"; exit 1; }
      echo "CapabilitySharing::$example() = true"
    done

[group('proofs')]
verify-ascent-wave-cuts ascent_dir=(ghq_root + "/github.com/tao3k/gerbil-ascent"):
    #!/usr/bin/env bash
    set -euo pipefail
    lean -DwarningAsError=true dev/proofs/lean/AscentWaveCuts.lean
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/wave-cuts.ss
    result="$(sysml -strict -no-record-cache -validate -calc 'AscentWaveCuts::Audit()' project.sysml dev/sysml)"
    grep -Eq '^  = true$' <<< "$result" || { echo "$result"; exit 1; }
    echo 'AscentWaveCuts::Audit() = true'

[group('proofs')]
verify-weight-window-quint:
    quint typecheck dev/proofs/quint/async-metal-pipeline/weight_window_decisions.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --weight-window

[group('proofs')]
verify-27b-weight-paths: verify-weight-window-lean verify-weight-window-quint
    sysml -strict -no-record-cache -validate -calc 'ServicePageReserve::WeightProbeDecisions()' project.sysml dev/sysml
    sysml -strict -no-record-cache -validate -calc 'CaptureReplay::GateUpFusionDecisions()' project.sysml dev/sysml
    sysml -strict -no-record-cache -validate -calc 'MixedAdmission::ColdWeightBatchDecisions()' project.sysml dev/sysml
    sysml -strict -no-record-cache -validate -calc 'MixedAdmission::LaterDecodeDecisions()' project.sysml dev/sysml

# Validate the revision-bound whole-engine research inventory.
[group('proofs')]
verify-engine-optimization-coverage:
    python3 dev/proofs/check_engine_optimization_coverage.py

[group('proofs')]
verify-policy-panel ascent_dir=(ghq_root + "/github.com/tao3k/gerbil-ascent"):
    #!/usr/bin/env bash
    set -euo pipefail
    lean -DwarningAsError=true dev/proofs/lean/PolicyPanel.lean
    lean -DwarningAsError=true dev/proofs/lean/ConditionalLabels.lean
    lean -DwarningAsError=true dev/proofs/lean/ChoicePrefix.lean
    gxi benchmarks/choice-prefix.ss
    lean -DwarningAsError=true dev/proofs/lean/RankHistory.lean
    lean -DwarningAsError=true dev/proofs/lean/VisionEditions.lean
    lean -DwarningAsError=true dev/proofs/lean/PageMaxSim.lean
    gxi benchmarks/image-page-plan.ss
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/policy-panel.ss
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/rank-history.ss
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/vision-editions.ss
    plan="$(mktemp)"
    trap 'rm -f "$plan"' EXIT
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/conditional-labels.ss --write-plan "$plan" --positions
    GERBIL_LOADPATH="{{ascent_dir}}/.gerbil/lib${GERBIL_LOADPATH:+:$GERBIL_LOADPATH}" gxi dev/proofs/ascent/first-layout.ss
    result="$(sysml -strict -no-record-cache -validate -calc 'PolicyPanel::Audit()' project.sysml dev/sysml)"
    grep -Eq '^  = true$' <<< "$result" || { echo "$result"; exit 1; }
    echo 'PolicyPanel::Audit() = true'

# Verify Org-SDD, SysML v2 traceability, active design-spec anti-drift links, & adversarial negative mutants
# via True-SMP Gerbil (`-:pN`) + FunFlow Durable-DAG (`PureCAS.` + `ParallelFrontierStrategy.`).
[group('proofs')]
verify-docs +dirs="docs/templates docs/rfcs docs/designs":
    @set -euo pipefail; \
    docs_gxi="$(command -v gxi)"; \
    if [ -n "{{ smp_gerbil_bin }}" ] && [ -x "{{ smp_gerbil_bin }}/gxi" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/funflow/durable-dag.ssi" ]; then \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" \
        DYLD_FALLBACK_LIBRARY_PATH="{{ native_runtime_dir }}:{{ smp_gerbil_home }}/lib" \
        GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}:{{ justfile_directory() }}" \
        {{ darwin_env }} \
        "{{ smp_gerbil_bin }}/gxi" "-:p{{ formal_workers }},max-heap={{ gerbil_max_heap }}" \
        dev/verify-docs-funflow.ss --workers "{{ formal_workers }}" \
        --gxi "$docs_gxi" \
        --gerbil-path "{{ gerbil_path }}" \
        --gerbil-loadpath "{{ kontinuum_loadpath }}" \
        {{ dirs }}; \
    else \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
        gxi dev/verify-docs-contracts.ss {{ dirs }}; \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
        gerbil test t/yanxu/Docs/org-contract-adversarial-test.ss; \
    fi
