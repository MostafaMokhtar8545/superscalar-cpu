#!/usr/bin/env python3
"""Policy C correctness, physical renaming evidence, and regression checks."""
import argparse
import contextlib
import csv
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
from types import SimpleNamespace

from isa import OPCODES, Program, assemble, assemble_text, run_reference, write_images
from run_tests import validate as validate_scalar
from run_milestone2 import LATENCIES, read_csv, regression_programs, validate as validate_b

ROOT = Path(__file__).resolve().parents[1]
FINAL = ROOT/"results/milestone3"
EVIDENCE = {"war_demo", "waw_demo", "worksheet_dependencies", "worksheet_unrenamed"}


def simulate(program, name, config, sim, args, wave=False):
    directory = getattr(args, "output_root", ROOT/"build/milestone3"/config)/name
    directory.mkdir(parents=True, exist_ok=True)
    write_images(program, directory/"program.hex", directory/"data.hex")
    command = [args.vvp, str(sim), f"+PROGRAM={directory/'program.hex'}", f"+DATA={directory/'data.hex'}",
               f"+TRACE={directory/'commit.csv'}", f"+STATE={directory/'state.txt'}",
               f"+ISSUES={directory/'issue.csv'}", f"+COMPLETIONS={directory/'completion.csv'}",
               f"+RENAMES={directory/'rename.csv'}", f"+CYCLES={directory/'cycles.csv'}"]
    if wave: command.append(f"+VCD={directory/'waves.vcd'}")
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, timeout=30)
    (directory/"simulation.log").write_text(result.stdout+result.stderr)
    return directory, result


def read_state(directory):
    regs, memory, metrics, utilization = {}, {}, None, None
    for line in (directory/"state.txt").read_text().splitlines():
        kind, *fields = line.split()
        if kind == "METRICS": metrics = list(map(int,fields))
        elif kind == "UTIL": utilization = list(map(int,fields))
        elif kind == "REG": regs[int(fields[0])] = int(fields[1],16)
        elif kind == "MEM": memory[int(fields[0])] = int(fields[1],16)
    assert len(regs)==48 and len(memory)==1024 and metrics, "Incomplete policy C state"
    return [regs[i] for i in range(48)], [memory[i] for i in range(1024)], metrics, utilization


def normalized_commit(row):
    writes, stores = bool(int(row["reg_write"])), bool(int(row["store"]))
    return (int(row["pc"],16), int(row["instruction"],16), writes,
            int(row["destination"]) if writes else 0, int(row["value"],16) if writes else 0,
            stores, int(row["address"],16) if stores else 0, int(row["store_value"],16) if stores else 0)


def validate(program, name, config, sim, args, latencies=None, export=False):
    latencies = LATENCIES if latencies is None else latencies
    expected_regs, expected_memory, expected_trace = run_reference(program)
    for index, value in program.expected_regs.items(): assert expected_regs[index]==value, f"{name}: manual register expectation"
    for index, value in program.expected_memory.items(): assert expected_memory[index]==value, f"{name}: manual memory expectation"
    directory, result = simulate(program,name,config,sim,args,wave=export and name in {"war_demo","waw_demo"})
    assert result.returncode==0, f"{config}/{name}: RTL failed\n{result.stdout}{result.stderr}"
    renames, issues, completions, commits, cycles = [read_csv(directory/file) for file in
        ("rename.csv","issue.csv","completion.csv","commit.csv","cycles.csv")]
    count=len(expected_trace)
    assert all(len(rows)==count for rows in (renames,issues,completions,commits)), "Missing/extra operation"
    assert [int(row["sequence"]) for row in renames]==list(range(count)), "Rename order changed"
    assert [int(row["sequence"]) for row in commits]==list(range(count)), "Commit order changed"
    issue_order=[int(row["sequence"]) for row in issues]
    complete_order=[int(row["sequence"]) for row in completions]
    assert sorted(issue_order)==list(range(count)) and sorted(complete_order)==list(range(count)), "Duplicate/missing issue/completion"
    issue_map={int(row["sequence"]):row for row in issues}
    completion_map={int(row["sequence"]):row for row in completions}
    commit_map={int(row["sequence"]):row for row in commits}
    releases, utilization, coverage = [0]*4, [0]*4, set()
    last_memory_commit=0
    for sequence, (rename, commit, expected) in enumerate(zip(renames,commits,expected_trace)):
        issue, complete = issue_map[sequence], completion_map[sequence]
        assert (int(rename["pc"],16),int(rename["instruction"],16))==expected[:2], "Rename PC mismatch"
        assert (int(issue["pc"],16),int(issue["instruction"],16))==expected[:2], "Issue PC mismatch"
        assert normalized_commit(commit)==expected, f"{config}/{name}: commit {sequence}\nRTL {normalized_commit(commit)}\nREF {expected}"
        assert int(complete["fault"])==0, "Legal instruction completed with a fault"
        if expected[2]:
            assert int(complete["value"],16)==expected[4], "Physical result differs from oracle"
            assert int(complete["new_phys"])==int(rename["new_phys"]), "Physical destination changed"
        op=OPCODES[expected[1]>>26]; coverage.add(op)
        unit, issue_cycle = int(issue["unit"]), int(issue["cycle"])
        allowed={2} if op in {"FADD","FMUL"} else {3} if op in {"LOAD","STORE","FLOAD","FSTORE"} else {0,1}
        assert unit in allowed and int(commit["unit"])==unit, "Wrong functional unit"
        latency=latencies.get(op,1)
        assert int(rename["cycle"])<issue_cycle, "Issued before entering instruction window"
        assert int(complete["cycle"])>=issue_cycle+latency, "Completed before latency elapsed"
        assert int(commit["cycle"])>int(complete["cycle"]), "Committed before result completion"
        utilization[unit]+=latency
        if unit==3:
            assert issue_cycle>last_memory_commit, "Memory instruction bypassed an older memory commit"
            last_memory_commit=int(commit["cycle"])
    # Unit reservations follow actual issue time, which deliberately differs
    # from sequence/commit order in policy C.
    for issue in issues:
        unit, issue_cycle = int(issue["unit"]), int(issue["cycle"])
        op = OPCODES[int(issue["instruction"],16)>>26]
        assert issue_cycle>=releases[unit], "Overlapping nonpipelined unit operations"
        releases[unit]=issue_cycle+latencies.get(op,1)
    actual_regs,actual_memory,metrics,actual_util=read_state(directory)
    assert actual_regs==expected_regs and actual_memory==expected_memory, f"{config}/{name}: final architectural state mismatch"
    assert metrics[1]==metrics[2]==count and len(cycles)==metrics[0], "Counter/table mismatch"
    assert actual_util==utilization, "Utilization differs from actual operation latencies"
    if program.expected_flushes is not None: assert metrics[6]==program.expected_flushes, "Branch flush count mismatch"
    if config=="C" and name=="war_demo":
        assert int(issue_map[3]["cycle"])<int(issue_map[2]["cycle"]), "WAR writer did not overtake older reader"
        assert renames[2]["source_b"]==renames[3]["old_phys"] and renames[2]["source_b"]!=renames[3]["new_phys"], "WAR source tag not preserved"
    if config=="C" and name=="waw_demo":
        assert renames[2]["new_phys"]!=renames[3]["new_phys"], "WAW writers share destination"
        assert int(completion_map[3]["cycle"])<int(completion_map[2]["cycle"]), "WAW false dependency still serialized completion"
        assert int(issue_map[4]["cycle"])<int(completion_map[2]["cycle"]), "Consumer did not follow younger physical definition"
    if name=="same_group_raw":
        assert renames[1]["source_a"]==renames[0]["new_phys"]==renames[1]["source_b"], "Same-group RAW rename bypass failed"
    if name=="same_group_waw":
        assert renames[0]["new_phys"]==renames[1]["old_phys"] and renames[0]["new_phys"]!=renames[1]["new_phys"], "Same-group WAW chain failed"
    if config=="C_pool" and name=="reclaim": assert metrics[5]>0, "Small physical pool never filled"
    out_of_order_issue=issue_order!=sorted(issue_order)
    out_of_order_completion=complete_order!=sorted(complete_order)
    row=dict(program=name,configuration=config,cycles=metrics[0],completed=metrics[1],committed=metrics[2],
             dual_issue_cycles=metrics[3],rob_full_cycles=metrics[4],pool_empty_cycles=metrics[5],redirects=metrics[6],
             cpi=round(metrics[0]/count,6),ipc=round(count/metrics[0],6),
             out_of_order_issue=out_of_order_issue,out_of_order_completion=out_of_order_completion)
    if export:
        for file in ("rename.csv","issue.csv","completion.csv","commit.csv","cycles.csv"):
            shutil.copyfile(directory/file,FINAL/f"{name}_C.{file}")
        if name in {"war_demo","waw_demo"}: shutil.copyfile(directory/"waves.vcd",FINAL/f"{name}_C.vcd")
    print(f"PASS {config:9s} {name:24s} cycles={metrics[0]:4d} committed={count:4d} issue_ooo={out_of_order_issue} complete_ooo={out_of_order_completion}")
    return row,coverage


def negative_tests(sim,args):
    bad_first=Program([0xfc000000,15<<26])
    bad_second=Program([8<<26 | 1<<21 | 7,0xfc000000,15<<26])
    cases=[("illegal",bad_first,0),("illegal_second",bad_second,1),
           ("invalid_fp_register",Program([16<<26 | 16<<21,15<<26]),0)]
    for name,instruction in (("load_alignment","LOAD r1,r0,2"),("store_alignment","STORE r0,r0,2"),
                             ("address_range","LOAD r1,r0,4096")):
        cases.append((name,assemble_text(instruction+"\nHALT"),0))
    cases.append(("fp_input",assemble_text(".data 0 0x7f800000\nFLOAD f0,0(r0)\nFADD f1,f0,f0\nHALT"),1))
    cases.append(("older_store",assemble_text("ADDI r1,r0,7\nSTORE r1,0(r0)\nLOAD r2,2(r0)\nSTORE r0,0(r0)\nHALT"),2))
    cases.append(("younger_effects",assemble_text(".data 0 0x7f800000\n.data 4 77\nFLOAD f0,0(r0)\nMUL r1,r0,r0\nFMUL f1,f0,f0\nSTORE r0,4(r0)\nADDI r2,r0,99\nHALT"),2))
    for name,program,prefix_count in cases:
        directory,result=simulate(program,"fault_"+name,"C",sim,args)
        assert result.returncode!=0 and "Processor fault at in-order commit" in result.stdout, f"{name}: expected precise fault"
        prefix=Program(program.words[:prefix_count]+[15<<26],program.memory.copy())
        regs,memory,trace=run_reference(prefix)
        actual_regs,actual_memory,metrics,_=read_state(directory)
        commits=read_csv(directory/"commit.csv")
        assert actual_regs==regs and actual_memory==memory and metrics[2]==prefix_count, f"{name}: fault violated architectural prefix"
        assert [normalized_commit(row) for row in commits]==trace[:-1], "Faulting/younger instruction committed"
        if name=="younger_effects":
            completed={int(row["sequence"]) for row in read_csv(directory/"completion.csv")}
            assert 3 in completed and 4 in completed, "Did not exercise completed-but-uncommitted younger effects"
    return len(cases)


def compile_ooo(args,name,parameters):
    sim=ROOT/"build"/f"ooo_{name}.vvp"
    command=[args.iverilog,"-g2012","-Wall","-Wno-timescale","-Wno-sensitivity-entire-array","-I","rtl","-s","tb_ooo"]
    command += [f"-Ptb_ooo.{key}={value}" for key,value in parameters.items()]
    command += ["-o",str(sim),*map(str,sorted((ROOT/"rtl").glob("*.v"))),"tb/tb_ooo.v"]
    result=subprocess.run(command,cwd=ROOT,text=True,capture_output=True,check=True)
    assert not result.stderr.strip(), result.stderr
    return sim


def selector_checks(args):
    for policy in range(3):
        sim=ROOT/"build"/f"selector_{policy}.vvp"
        command=[args.iverilog,"-g2012","-Wall","-Wno-timescale","-Wno-sensitivity-entire-array","-I","rtl",
                 "-s","tb_policy_select",f"-Ptb_policy_select.POLICY={policy}","-o",str(sim),
                 *map(str,sorted((ROOT/"rtl").glob("*.v"))),"tb/tb_policy_select.v"]
        subprocess.run(command,cwd=ROOT,check=True,capture_output=True,text=True)
        result=subprocess.run([args.vvp,str(sim)],cwd=ROOT,check=True,capture_output=True,text=True,timeout=30)
        assert f"PASS policy selector {policy}" in result.stdout


def export_evidence():
    lines=["# Milestone 3 renaming and scheduling evidence","",
           "Generated by `make test-m3`. I0, I1, ... are dynamic program-order sequence numbers.",
           "C completes physical results out of order and commits architectural results in order.","",
           "WAR proof: in war_demo, I3 writes a new r1 physical register before waiting I2 reads its preserved old r1 tag.",
           "WAW proof: in waw_demo, I2/I3 write different physical registers; I3 completes first and I4 uses I3's result.",""]
    for name in sorted(EVIDENCE):
        renames=read_csv(FINAL/f"{name}_C.rename.csv")
        issues={r["sequence"]:r for r in read_csv(FINAL/f"{name}_C.issue.csv")}
        completes={r["sequence"]:r for r in read_csv(FINAL/f"{name}_C.completion.csv")}
        commits={r["sequence"]:r for r in read_csv(FINAL/f"{name}_C.commit.csv")}
        bissues={r["sequence"]:r for r in read_csv(ROOT/"build/milestone2/B/milestone3_compare"/name/"issue.csv")}
        bcompletes={r["sequence"]:r for r in read_csv(ROOT/"build/milestone2/B/milestone3_compare"/name/"completion.csv")}
        parent="milestone3" if name in {"war_demo","waw_demo"} else "milestone2"
        lines += [f"## {name}","",f"[Program](../../programs/{parent}/{name}.asm)","",
                  "| Instruction | Source tags A/B | New destination | B issue | B complete | C issue | C complete | C commit |",
                  "| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |"]
        for r in renames:
            seq=r["sequence"]; dest="P"+r["new_phys"] if int(r["write"]) else "-"
            lines.append(f"| I{seq} @ 0x{r['pc']} | P{r['source_a']} / P{r['source_b']} | {dest} | "
                         f"{bissues[seq]['cycle']} | {bcompletes[seq]['cycle']} | {issues[seq]['cycle']} | {completes[seq]['cycle']} | {commits[seq]['cycle']} |")
        lines += ["","| Cycle | Issue | INT0 | INT1 | FP | LSU | Complete | Commit |",
                  "| ---: | --- | --- | --- | --- | --- | --- | --- |"]
        for row in read_csv(FINAL/f"{name}_C.cycles.csv"):
            def labels(keys):
                return ", ".join("I"+row[k] for k in keys if int(row[k])>=0) or "-"
            lines.append("| "+" | ".join([row["cycle"],labels(("issue0","issue1")),
                *[labels((k,)) for k in ("int0","int1","fp","lsu")],labels(("complete0","complete1")),labels(("commit0","commit1"))])+" |")
        lines.append("")
    (FINAL/"renaming_evidence.md").write_text("\n".join(lines))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vvp",default="vvp"); parser.add_argument("--iverilog",default="iverilog")
    parser.add_argument("--program",type=Path)
    args=parser.parse_args()
    sim=ROOT/"build/ooo_C.vvp"
    if args.program:
        validate(assemble(args.program),args.program.stem,"C",sim,args)
        return
    FINAL.mkdir(parents=True,exist_ok=True)
    programs=regression_programs()+[(p.stem,assemble(p)) for p in sorted((ROOT/"programs/milestone3").glob("*.asm"))]
    rows,coverage=[],set()
    scalar_args=SimpleNamespace(vvp=args.vvp,sim=ROOT/"build/scalar.vvp")
    for name,program in programs:
        row,covered=validate(program,name,"C",sim,args,export=name in EVIDENCE)
        with contextlib.redirect_stdout(io.StringIO()):
            baseline=validate_scalar(program,f"milestone3/scalar/{name}",scalar_args)
        row["scalar_cycles"]=baseline["cycles"]
        row["speedup_over_scalar"]=round(baseline["cycles"]/row["cycles"],6)
        row["policy_b_cycles"]=""
        if name in EVIDENCE:
            b,_=validate_b(program,f"milestone3_compare/{name}","B",ROOT/"build/superscalar_B.vvp",args)
            row["policy_b_cycles"]=b["cycles"]
            if name in {"war_demo","waw_demo"}:
                for filename in ("issue.csv","completion.csv"):
                    shutil.copyfile(ROOT/"build/milestone2/B/milestone3_compare"/name/filename,FINAL/f"{name}_B.{filename}")
        rows.append(row); coverage |= covered
    assert coverage==set(OPCODES.values()), "Missing ISA coverage"
    faults=negative_tests(sim,args)
    variants=[("C_pool",dict(PHYS_REGS=50,ROB_SIZE=8,QUEUE_DEPTH=2)),
              ("C_small",dict(PHYS_REGS=52,ROB_SIZE=2,QUEUE_DEPTH=2)),
              ("C_uniform",dict(MUL_LATENCY=1,FADD_LATENCY=1,FMUL_LATENCY=1,LSU_LATENCY=1)),
              ("C_long",dict(MUL_LATENCY=4,FADD_LATENCY=2,FMUL_LATENCY=6,LSU_LATENCY=3))]
    variant_count=0
    for config,parameters in variants:
        variant_sim=compile_ooo(args,config,parameters)
        latencies={op:parameters.get(op+"_LATENCY",latency) for op,latency in LATENCIES.items()}
        for op in ("LOAD","STORE","FLOAD","FSTORE"): latencies[op]=parameters.get("LSU_LATENCY",2)
        for name in ("reclaim","same_group_waw","same_group_raw","hazards_demo","fp_vectors","rename_branch"):
            validate(dict(programs)[name],name,config,variant_sim,args,latencies)
            variant_count+=1
    selector_checks(args)
    with (FINAL/"summary.csv").open("w",newline="") as stream:
        writer=csv.DictWriter(stream,fieldnames=list(rows[0])); writer.writeheader(); writer.writerows(rows)
    (FINAL/"verification.json").write_text(json.dumps(dict(
        correctness_runs=len(rows),committed_instructions_checked=sum(r["committed"] for r in rows),
        precise_fault_checks=faults,parameter_variant_runs=variant_count,policy_selector_checks=3,
        opcode_coverage=sorted(coverage),default_parameters=dict(ROB_SIZE=16,PHYS_REGS=64,QUEUE_DEPTH=8),
        configurations=[dict(name=n,parameters=p) for n,p in variants]),indent=2)+"\n")
    export_evidence()
    print(f"\nPASS Milestone 3: {len(rows)} C programs, {faults} precise-fault checks, {variant_count} parameter variants, 3 policy selectors.")


if __name__=="__main__":
    try: main()
    except (AssertionError,ValueError,OSError,subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}",file=sys.stderr); sys.exit(1)
