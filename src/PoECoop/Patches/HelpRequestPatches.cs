using System;
using System.Collections.Generic;
using System.Reflection;
using System.Reflection.Emit;
using AI.Plan;
using HarmonyLib;
using UnityEngine;

namespace PoECoop.Patches
{
    [HarmonyPatch(typeof(AIController), "HandleRequestHelpEvent", typeof(GameEventArgs))]
    internal static class AIController_HandleRequestHelpEvent
    {
        private static IEnumerable<CodeInstruction> Transpiler(IEnumerable<CodeInstruction> instructions)
        {
            var code = new List<CodeInstruction>(instructions);
            MethodInfo original = typeof(TargetScanner).GetMethod(nameof(TargetScanner.SetDefaultPosition),
                BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly, null, new[] { typeof(Vector3) }, null);
            var calls = code.FindAll(i => original != null && i.Is(OpCodes.Callvirt, original));
            if (original == null || original.ReturnType != typeof(void)
                || calls.Count != 1 || !HasScannerFallback(code, original))
            {
                Plugin.Log.LogWarning("AIController.HandleRequestHelpEvent: unexpected scanner or attack fallback IL"
                    + " (" + calls.Count + " SetDefaultPosition calls). Leaving method unchanged.");
                return code;
            }

            // Keep the original stack inputs, labels and exception blocks on this instruction.
            calls[0].opcode = OpCodes.Call;
            calls[0].operand = new Action<TargetScanner, Vector3>(SetDefaultPosition).Method;
            return code;
        }

        private static bool HasScannerFallback(List<CodeInstruction> code, MethodInfo original)
        {
            Type approach = typeof(ApproachTarget);
            PropertyInfo scanner = approach.GetProperty(nameof(ApproachTarget.TargetScanner));
            FieldInfo objects = typeof(GameEventArgs).GetField(nameof(GameEventArgs.GameObjectData));
            if (objects == null) return false;

            CodeMatch Local(string name) => new CodeMatch(i => i.IsLdloc(), name);
            CodeMatch Call(OpCode op, MethodInfo method) => new CodeMatch(i => method != null && i.Is(op, method));

            var match = new CodeMatcher(code).MatchEndForward(
                Local("assign"), OpCodes.Ldarg_0,
                Call(OpCodes.Call, typeof(AIController).GetMethod(nameof(AIController.GetTargetScanner), Type.EmptyTypes)),
                Call(OpCodes.Callvirt, scanner?.SetMethod),
                Local("read"), Call(OpCodes.Callvirt, scanner?.GetMethod),
                OpCodes.Ldarg_1, new CodeMatch(OpCodes.Ldfld, objects), OpCodes.Ldc_I4_1, OpCodes.Ldelem_Ref,
                Call(OpCodes.Callvirt, typeof(GameObject).GetProperty(nameof(GameObject.transform))?.GetMethod),
                Call(OpCodes.Callvirt, typeof(Transform).GetProperty(nameof(Transform.position))?.GetMethod),
                Call(OpCodes.Callvirt, original),
                Local("target"), OpCodes.Ldarg_1, new CodeMatch(OpCodes.Ldfld, objects), OpCodes.Ldc_I4_1, OpCodes.Ldelem_Ref,
                Call(OpCodes.Callvirt, approach.GetProperty(nameof(ApproachTarget.Target))?.SetMethod),
                Local("test"), Call(OpCodes.Callvirt, scanner?.GetMethod),
                new CodeMatch(i => i.opcode == OpCodes.Brtrue || i.opcode == OpCodes.Brtrue_S, "skip"),
                Local("fallback"), new CodeMatch(i => i.IsLdloc()),
                Call(OpCodes.Call, typeof(AIController).GetMethod(nameof(AIController.GetPrimaryAttack), new[] { typeof(GameObject) })),
                Call(OpCodes.Callvirt, approach.GetProperty(nameof(ApproachTarget.Attack))?.SetMethod));

            // The non-null branch must skip the fallback on the very same ApproachTarget.
            if (!match.IsValid || !(match.NamedMatch("skip").operand is Label skip)
                || !match.Advance(1).IsValid || !match.Labels.Contains(skip)) return false;
            CodeInstruction state = match.NamedMatch("assign");
            foreach (string name in new[] { "read", "target", "test", "fallback" })
            {
                CodeInstruction load = match.NamedMatch(name);
                if (load.opcode != state.opcode || !Equals(load.operand, state.operand)) return false;
            }
            return true;
        }

        private static void SetDefaultPosition(TargetScanner scanner, Vector3 position)
        {
            if (scanner == null && Plugin.IsHost)
            {
                PerfStats.Count("combat.help_no_scanner");
                return;
            }
            scanner.SetDefaultPosition(position);
        }
    }
}
