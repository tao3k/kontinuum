// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint model of Kontinuum's Unified Tile Pipeline & SRFI-226 Effect
// Linearity (ADR-0003). Formally verifies that:
//   1. Linear-one-shot device/RDMA tasks execute at most once (no effect replay)
//      even under multi-shot continuation branching of pure COW tasks;
//   2. Cross-device task dependency ordering is strictly respected;
//   3. Exclusive device buffer write ownership has zero concurrent write races;
//   4. Structured nursery cancellation drains cleanly with zero leaked buffers.
module tile_task_effect_safety {
  type TaskId = int
  type BufId = int
  type State = str // "pending" | "running" | "done" | "aborted"

  // Canonical 4-task cross-device pipeline:
  //   1: qkv-proj    (linear-one-shot, gpu0,  deps={})
  //   2: kv-transfer (linear-one-shot, link0, deps={1})
  //   3: pref-norm   (pure-cow-multishot, gpu1, deps={})
  //   4: tree-attn   (linear-one-shot, gpu1,  deps={2, 3})
  pure val TASK_IDS: Set[TaskId] = Set(1, 2, 3, 4)
  pure val LINEAR_TASKS: Set[TaskId] = Set(1, 2, 4)
  pure val PURE_TASKS: Set[TaskId] = Set(3)
  pure val BUF_IDS: Set[BufId] = Set(1, 2, 3, 4)

  pure def taskDeps(t: TaskId): Set[TaskId] =
    if (t == 2) Set(1)
    else if (t == 4) Set(2, 3)
    else Set()

  var taskState: TaskId -> State
  var execCount: TaskId -> int
  var bufOwner: BufId -> int       // 0 = unowned, >0 = active owning TaskId
  var nurseryCancelled: bool

  action init = all {
    taskState' = TASK_IDS.mapBy(_ => "pending"),
    execCount' = TASK_IDS.mapBy(_ => 0),
    bufOwner' = BUF_IDS.mapBy(_ => 0),
    nurseryCancelled' = false,
  }

  // Launch a ready task once all predecessor dependencies are done and its
  // exclusive output buffer is free. Linear tasks require execCount == 0.
  action startTask(t: TaskId): bool = all {
    not(nurseryCancelled),
    taskState.get(t) == "pending",
    taskDeps(t).forall(d => taskState.get(d) == "done"),
    bufOwner.get(t) == 0,
    LINEAR_TASKS.contains(t) implies execCount.get(t) == 0,
    taskState' = taskState.set(t, "running"),
    execCount' = execCount.set(t, execCount.get(t) + 1),
    bufOwner' = bufOwner.set(t, t),
    nurseryCancelled' = nurseryCancelled,
  }

  // Complete a running device task and release its exclusive write lock.
  action completeTask(t: TaskId): bool = all {
    taskState.get(t) == "running",
    bufOwner.get(t) == t,
    taskState' = taskState.set(t, "done"),
    execCount' = execCount,
    bufOwner' = bufOwner.set(t, 0),
    nurseryCancelled' = nurseryCancelled,
  }

  // Multi-shot continuation fork/replay: STRICTLY permitted ONLY for pure COW
  // tasks (PURE_TASKS) whose downstream consumers have NOT yet started reading
  // its buffer (guard proven necessary by Quint counterexample 0x67ad584bee771187).
  action replayPureContinuationTask(t: TaskId): bool = all {
    not(nurseryCancelled),
    PURE_TASKS.contains(t),
    taskState.get(t) == "done",
    bufOwner.get(t) == 0,
    TASK_IDS.forall(u => taskDeps(u).contains(t) implies taskState.get(u) == "pending"),
    execCount.get(t) < 3,
    taskState' = taskState.set(t, "running"),
    execCount' = execCount.set(t, execCount.get(t) + 1),
    bufOwner' = bufOwner.set(t, t),
    nurseryCancelled' = nurseryCancelled,
  }

  // Structured nursery cancellation: aborts all non-done tasks and reclaims all
  // active device buffer write locks deterministically.
  action cancelPipelineNursery: bool = all {
    not(nurseryCancelled),
    nurseryCancelled' = true,
    taskState' = TASK_IDS.mapBy(t =>
      if (taskState.get(t) == "done") "done" else "aborted"),
    execCount' = execCount,
    bufOwner' = BUF_IDS.mapBy(_ => 0),
  }

  action step = any {
    nondet t = TASK_IDS.oneOf()
    startTask(t),
    nondet t = TASK_IDS.oneOf()
    completeTask(t),
    nondet t = TASK_IDS.oneOf()
    replayPureContinuationTask(t),
    cancelPipelineNursery,
  }

  // Invariant 1: No side-effecting linear-one-shot GPU/RDMA task ever replays (>1).
  val invNoLinearEffectReplay: bool =
    LINEAR_TASKS.forall(t => execCount.get(t) <= 1)

  // Invariant 2: Dependency ordering strictly preserved for all running/done tasks.
  val invDependencyOrderPreserved: bool =
    TASK_IDS.forall(t =>
      (taskState.get(t) == "running" or taskState.get(t) == "done")
        implies taskDeps(t).forall(d => taskState.get(d) == "done"))

  // Invariant 3: Exclusive write buffer ownership matches running tasks 1:1.
  val invExclusiveBufferOwnership: bool =
    TASK_IDS.forall(t =>
      (taskState.get(t) == "running") == (bufOwner.get(t) == t))

  // Invariant 4: Cooperative nursery cancellation leaves zero leaked buffer locks.
  val invCancelReclaimsAllResources: bool =
    nurseryCancelled implies BUF_IDS.forall(b => bufOwner.get(b) == 0)

  val invAll: bool = and {
    invNoLinearEffectReplay,
    invDependencyOrderPreserved,
    invExclusiveBufferOwnership,
    invCancelReclaimsAllResources,
  }
}
