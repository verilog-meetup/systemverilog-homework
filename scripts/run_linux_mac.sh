#!/bin/sh

set -eu

#-----------------------------------------------------------------------------

if [ "$OSTYPE" = "cygwin" ] ||
   [ "$OSTYPE" = "msys"   ]
then
    default_icarus_install_path="/c/iverilog"

    if ! command -v iverilog > /dev/null 2>&1 &&
       [ -d "$default_icarus_install_path" ]
    then
        export PATH="${PATH:+$PATH:}$default_icarus_install_path/bin:$default_icarus_install_path/gtkwave/bin"
    fi
fi

#-----------------------------------------------------------------------------

waveform_viewer="gtkwave"
# waveform_viewer="surfer"
synth_type="generic"

#-----------------------------------------------------------------------------
# Utility functions
#-----------------------------------------------------------------------------

find_path()
{
    search_path=$1
    i=0

    while [ "$i" -lt 3 ]
    do
        [ -d "$search_path" ] && break
        search_path=../$search_path
        i=$((i + 1))
    done

    if [ -d "$search_path" ]
    then
        echo "$search_path"
    else
        echo "none"
    fi
}

#-----------------------------------------------------------------------------

import_files()
{
    import=$(echo "$1" | sed -e 's/common/import/g')

    if ! [ -d "$import/original/cvw" ]
    then
        mkdir -p "$import"
        git clone --depth 1 https://github.com/chipdesignschool/cvw.git "$import/original/cvw"
    fi

    rm    -rf "$import/preprocessed"
    mkdir -p  "$import/preprocessed/cvw"

    # "$import/original/cvw/src/cache"/*.*                        \
    # "$import/original/cvw/src/generic/mem/ram1p1rwbe.sv"        \
    # "$import/original/cvw/src/generic/mem/ram1p1rwe.sv"         \

    cp -r  \
       "$import/original/cvw/config/rv32gc/config.vh"              \
       "$import/original/cvw/config/shared/BranchPredictorType.vh" \
       "$import/original/cvw/config/shared/config-shared.vh"       \
       "$import/original/cvw/src/fpu"/*/*                          \
       "$import/original/cvw/src/fpu"/*.*                          \
       "$import/original/cvw/src/generic"/*.*                      \
       "$import/original/cvw/src/generic/flop"/*.*                 \
       "$import/preprocessed/cvw"

    sed -i -e 's/#(P) //g' "$import/preprocessed/cvw/"*
    sed -i -e 's/P\./  /g' "$import/preprocessed/cvw/"*
    sed -i -e 's/import cvw::\*;  #(parameter cvw_t P) //g' "$import/preprocessed/cvw"/*
    sed -i -e '/import cvw::\*; #(parameter cvw_t P,[[:space:]]*$/{N;s/import cvw::\*; #(parameter cvw_t P,[[:space:]]*\n[[:space:]]*/#(/}' "$import/preprocessed/cvw"/*
    sed -i -e 's/\(cacheway #(\)P, /\1/' "$import/preprocessed/cvw"/*
    sed -i -e 's/import cvw::\*[[:space:]]*; //' "$import/preprocessed/cvw"/*

    sed -i -e 's/, parameter type TYPE=logic \[WIDTH-1:0\]//g' \
        "$import/preprocessed/cvw/flopenl.sv"

    sed -i -e 's/ TYPE / logic [WIDTH-1:0] /g' \
        "$import/preprocessed/cvw/flopenl.sv"

    sed -i -e 's/module fmalza #(WIDTH, NF) /module fmalza #(parameter WIDTH = 0, NF = 0) /g' \
        "$import/preprocessed/cvw/fmalza.sv"

    sed -i -e 's/(parameter FLEN)/(parameter FLEN=64)/g' \
        "$import/preprocessed/cvw/fregfile.sv"

    sed -i -e 's/ var / /g' \
        "$import/preprocessed/cvw/or_rows.sv"
}

#-----------------------------------------------------------------------------

run_icarus()
{
    extra_args=$1

    # $extra_args has to be unquoted here, otherwise it would pass as a single argument
    # shellcheck disable=SC2086
    iverilog -g2012                  \
             -o sim.out              \
             $extra_args             \
             >> log.txt 2>&1         \
             && vvp sim.out          \
             >> log.txt 2>&1

}

#-----------------------------------------------------------------------------

run_verilator()
{
    extra_args=$1

    # $extra_args has to be unquoted here, otherwise it would pass as a single argument
    # shellcheck disable=SC2086
    verilator --lint-only      \
              -Wall            \
              --timing         \
              $lint_rules_path \
              $extra_args      \
              >> lint.txt 2>&1

}

#-----------------------------------------------------------------------------

run_yosys()
{
    top_module=$1
    files=$2
    task_specific_deps=$3
    synth_asic_dir=$(find_path "../synth_asic")

    if [ "$synth_type" = "asic" ] || [ "$synth_type" = "asic_sta" ]
    then
        synth_cmd="tcl ${synth_asic_dir}/synth.tcl"
    else
        synth_cmd="synth -flatten; tee -a synth_results.txt stat"
    fi

    if ! yosys -p "read_slang --single-unit $task_specific_deps --top $top_module $files; $synth_cmd"
    then
        printf "Synthesis error\n"
        exit 1
    fi

    if [ "$synth_type" = "asic_sta" ]
    then

         printf "\nSTA report:\n\n" >> synth_results.txt 2>&1
        RTL_TOP=$top_module sta -no_splash "${synth_asic_dir}/sta.tcl" | tee -a synth_results.txt
    fi
}

#-----------------------------------------------------------------------------

prompt_to_clone_if_repo_not_found()
{
    common_path=$1
    import_path=$(find_path "../import/preprocessed/cvw")

    if [ "$import_path" = "none" ]
    then
        printf "You need to import external files in order to verify some exercises.\n"
        printf "Needed files are located at https://github.com/openhwgroup/cvw\n"
        printf "Clone third-party repository from GitHub? [y/N] "

        read -r input

        if [ "$input" = "y" ] || [ "$input" = "Y" ]
        then
            import_files "$common_path"
            find_path "../import/preprocessed/cvw"
        else
            return 1
        fi
    fi
    return 0
}

#-----------------------------------------------------------------------------

check_iverilog_executable()
{
    if ! command -v iverilog > /dev/null 2>&1
    then
        printf "%s\n"                                                \
               "ERROR: Icarus Verilog (iverilog) is not in the path" \
               "or cannot be run."                                   \
               "See README.md file in the package directory"         \
               "for the instructions how to install Icarus."         \
               "Press enter"

        read -r enter
        exit 1
    fi
}

#-----------------------------------------------------------------------------

check_yosys_executable()
{
    if ! command -v yosys > /dev/null 2>&1
    then
        printf "%s\n"                                        \
               "ERROR: Yosys is not in the path"             \
               "or cannot be run."                           \
               "See README.md file in the package directory" \
               "for the instructions how to install Yosys."  \
               "Press enter"

        read -r enter
        exit 1
    fi

    if ! yosys -p "slang_version" > /dev/null 2>&1
    then
        printf "%s\n"                                                 \
               "ERROR: Yosys version is too old, read_slang command"  \
               "is not supported. Please update Yosys to support new" \
               "slang frontend. Either download with OSS-CAD-SUITE"   \
               "distribution or build from source"                    \
               "Press enter"

        read -r enter
        exit 1
    fi
}

#-----------------------------------------------------------------------------

check_opensta_executable()
{
    if ! command -v sta > /dev/null 2>&1
    then
        printf "%s\n"                                         \
               "ERROR: OpenSTA is not in the path"            \
               "or cannot be run."                            \
               "See README.md file in the package directory"  \
               "for the instructions how to install OpenSTA." \
               "Press enter"

        read -r enter
        exit 1
    fi
}

#-----------------------------------------------------------------------------

check_verilator_setup()
{
    if ! command -v verilator > /dev/null 2>&1
    then
        printf "%s\n"                                                             \
               "ERROR [-l | --lint]: Verilator is not in the path"                \
               "or cannot be run."                                                \
               "See README.md file in the package directory for the instructions" \
               "how to install Verilator."                                        \
               "Press enter"

        read -r enter
        exit 1
    fi

    lint_rules_path="../.lint_rules.vlt"
    i=0

    while [ "$i" -lt 3 ]
    do
        [ -f $lint_rules_path ] && break
        lint_rules_path=../$lint_rules_path
        i=$((i + 1))
    done

    if ! [ -f $lint_rules_path ]
    then
        printf "%s\n"                                             \
               "ERROR: Config file for Verilator cannot be found" \
               "Press enter"

        read -r enter
        exit 1
    fi
}

#-----------------------------------------------------------------------------

prepare_wally_env()
{
    choice=$1
    if [ "$choice" -eq 0 ]
    then
        prompt_to_clone_if_repo_not_found "$common_path"
        choice=$?

        if [ $choice -eq 0 ]
        then
            extra_args="$extra_args
                        -I $import_path
                        -I $common_path
                        $import_path/config.vh
                        $import_path/*.sv
                        $common_path/wally_fpu/*.sv
                        $d*.sv"
        fi
    fi

    return "$choice"
}

#-----------------------------------------------------------------------------
# Main functions
#-----------------------------------------------------------------------------

simulate_rtl()
{
    check_iverilog_executable

    if [ -f program.s ]
    then
        run_assembly
    fi

    rm -f sim.out
    rm -f dump.vcd
    rm -f log.txt

    common_path=$(find_path "../common")
    extra_args=""
    choice=0

    if [ -f tb.sv ] || [ -f testbench.sv ]
    then
        # Testbench is in the same directory with the script (HW 05)
        extra_args="$extra_args ./*.sv"
        run_icarus "$extra_args"
    elif [ -d "testbenches" ]
    then
        # It is isqrt exercise
        extra_args="$extra_args
                    -I $common_path
                    -I testbenches
                    testbenches/*.sv
                    $common_path/isqrt/*.sv
                    *.sv"

        run_icarus "$extra_args"
    else
        # Enter each directory in homework
        for d in */
        do
            extra_args=""

            if [ -d "$d"testbenches ]
            then
            # It is isqrt exercise
            extra_args="$extra_args
                        -I $common_path
                        -I $d
                        -I ${d}testbenches
                        ${d}testbenches/*.sv
                        $common_path/isqrt/*.sv
                        $d*.sv"
            # elif [ -f "$d"testbench.sv ] && grep -q "realtobits\|cache" "$d"testbench.sv;
            elif [ -f "$d"testbench.sv ] && grep -q "realtobits" "$d"testbench.sv;
            then
                # It is an exercise with Wally CPU blocks
                prepare_wally_env "$choice"

                # Don't add solution_submodules if we haven't imported Wally CPU
                if [ -d "$d"solution_submodules ] && [ "$choice" -eq 0 ]
                then
                    extra_args="$extra_args
                                -I  ${d}solution_submodules
                                ${d}solution_submodules/*.sv"
                fi

            else
                # It is a regular exercise with a testbench in each dir
                extra_args="$extra_args
                            -I $common_path
                            $d*.sv"
            fi
            # Run icarus with specific arguments
            run_icarus "$extra_args"
        done
    fi

    # Don't print iverilog warning about not supporting constant selects
    sed -i -e '/sorry: constant selects/d' log.txt
    # Don't print $finish calls to make log cleaner
    sed -i -e '/finish called/d' log.txt

    grep -e PASS -e FAIL -e ERROR -e Error -e error -e Timeout -e ++ log.txt \
        | sed -e 's/PASS/\x1b[0;32m&\x1b[0m/g' -e 's/FAIL/\x1b[0;31m&\x1b[0m/g'
}

#-----------------------------------------------------------------------------

lint_code()
{
    common_path=$(find_path "../common")
    check_verilator_setup

    rm -f lint.txt

    extra_args="-I$common_path"

    if [ -f tb.sv ]
    then
        extra_args="$extra_args
                    *.sv
                    -top tb"

        run_verilator "$extra_args"
    elif [ -d testbenches ]
    then
        extra_args="$extra_args
                    -I$common_path/isqrt
                    -Itestbenches
                    testbenches/*.sv
                    *.sv
                    -top tb"

        run_verilator "$extra_args"
    else
        for d in */
        do
            extra_args="-I$common_path"

            {
                printf "==============================================================\n"
                printf "Task: %s\n" "$d"
                printf "==============================================================\n\n"
            } >> lint.txt

            if [ -d "$d"testbenches ]
            then
                extra_args="$extra_args
                            -I$common_path/isqrt
                            -I${d}testbenches
                            -I${d}
                            ${d}testbenches/*.sv
                            ${d}*.sv
                            -top tb"
            else
                # if [ -f "$d"testbench.sv ] && grep -q "realtobits\|cache" "$d"testbench.sv;
                if [ -f "$d"testbench.sv ] && grep -q "realtobits" "$d"testbench.sv;
                then
                    import_path=$(find_path "../import/preprocessed/cvw")

                    if [ "$import_path" = "none" ]
                    then
                        continue
                    fi

                    if [ -d "$d"solution_submodules ]
                    then
                        extra_args="$extra_args
                                    -I  ${d}solution_submodules
                                    ${d}solution_submodules/*.sv"
                    fi

                    extra_args="$extra_args
                                -I$import_path
                                $import_path/config.vh
                                -y $common_path/wally_fpu/*.sv
                                -y $import_path/wally_fpu"
                fi

                extra_args="$extra_args
                            ${d}*.sv
                            -top testbench"
            fi

            run_verilator "$extra_args"
        done
    fi

    sed -i -e '/- Verilator:/d' lint.txt
    sed -i -e '/- V e r i l a t i o n/d' lint.txt
}

#-----------------------------------------------------------------------------

find_tops_and_synth()
{
    test_dir=$1
    task_specific_deps="$2"

    if [ -z "$test_dir" ]
    then
        homework_num=$(basename "$PWD" | cut -d_ -f1-1)
    else
        homework_num=$(echo "$test_dir" | cut -d_ -f1-1)
    fi

    # We need expanded list
    # shellcheck disable=SC2086
    set -- ${test_dir}[0-9][0-9]_[0-9][0-9]*.sv
    # All files in a task dir that might be needed for synthesis
    test_dir_files="$*"

    # shellcheck disable=SC2086
    set -- ${test_dir}${homework_num}_[0-9][0-9]*.sv
    # Only files from this homework for top module extraction
    test_dir_task_files="$*"

    for task_file in $test_dir_task_files; do
        [ -e "$task_file" ] || continue
        synth_tops=$(sed -nE 's/^[[:space:]]*module ([^ (]+).*/\1/p' "$task_file")

        # Some exercises are in 1 file with multiple modules (examples + task)
        # Synthesize each module as top
        printf '%s\n' "$synth_tops" | while IFS= read -r top; do
            run_yosys "$top" "$test_dir_files" "$task_specific_deps"
        done
    done
}

#-----------------------------------------------------------------------------

print_task_header()
{
    dir=$1
    { printf "==================================================================\n"
      printf "%s\n" "${dir%/}"
      printf "==================================================================\n"
    } >> synth_results.txt 2>&1
}

#-----------------------------------------------------------------------------

synthesize()
{
    check_yosys_executable

    if [ "$synth_type" = "asic_sta" ]
    then
        check_opensta_executable
    fi

    rm -f synth_results.txt

    common_path=$(find_path "../common")
    choice=0

    # Regular exercise
    if [ -f testbench.sv ]
    then
        find_tops_and_synth "" ""
    # isqrt exercise
    elif [ -d testbenches ]
    then
        isqrt_files="$common_path/isqrt/*.sv *.sv"
        find_tops_and_synth "" "$isqrt_files"
    # CPU exercise
    elif [ -f sr_cpu.sv ]
    then
        run_yosys "sr_cpu" "*.sv" ""
    else
        # Enter each directory in homework
        for d in */
        do
            print_task_header "$d"

            # isqrt exercise
            if [ -d "$d"testbenches ]
            then
                isqrt_files="$common_path/isqrt/*.sv $d*.sv"
                find_tops_and_synth "$d" "$isqrt_files"
            # Wally FPU exercise
            elif [ -f "$d"testbench.sv ] && grep -q "realtobits" "$d"testbench.sv;
            then

                if ! prompt_to_clone_if_repo_not_found "$common_path"
                then
                    continue
                fi

                solution_files=""
                # Source solution dir in private repo
                if [ -d "$d"solution_submodules ]
                then
                    solution_files="${d}solution_submodules/*.sv"
                fi

                import_path=$(find_path "../import/preprocessed/cvw")

                wally_files="-I$import_path $import_path/config.vh $import_path/*.sv $common_path/wally_fpu/*.sv"

                find_tops_and_synth "$d" "$wally_files $solution_files"
            # Cache exercise
            elif [ -f "$d"dm_cache_fsm.sv ]
            then
                run_yosys "dm_cache_fsm" "${d}dm_*.sv" "${d}*_pkg.sv \
                           --blackboxed-module dm_cache_tag --blackboxed-module dm_cache_data"
            # Regular exercise
            else
                find_tops_and_synth "$d" ""
            fi
        done
    fi

    sed -i "/Printing statistics./d" synth_results.txt
}
#-----------------------------------------------------------------------------

run_assembly()
{
    rars_jar=rars1_6.jar

    #  nc                              - Copyright notice will not be displayed
    #  a                               - assembly only, do not simulate
    #  ae<n>                           - terminate RARS with integer exit code if an assemble error occurs
    #  dump .text HexText program.hex  - dump segment .text to program.hex file in HexText format

    rars_args="nc a ae1 dump .text HexText program.hex"

    if command -v rars > /dev/null 2>&1
    then
        rars_cmd=rars
    else
        if ! command -v java > /dev/null 2>&1
        then
            printf "%s\n"                                             \
                   "ERROR: java is not in the path or cannot be run." \
                   "java is needed to run RARS,"                      \
                   "a RISC-V instruction set simulator."              \
                   "You can install it using"                         \
                   "'sudo apt-get install default-jre'"               \
                   "Press enter"

            read -r enter
            exit 1
        fi

        rars_cmd="java -jar ../../bin/$rars_jar"
    fi

    # $rars_args has to be unquoted in order to pass as multiple arguments
    # shellcheck disable=SC2086
    if ! $rars_cmd $rars_args program.s >> log.txt 2>&1
    then
        printf "ERROR: assembly failed. See log.txt.\n"
        grep Error log.txt
        printf "Press enter\n"
        read -r enter
        exit 1
    fi
}

#-----------------------------------------------------------------------------

open_waveform()
{
    if [ -f dump.vcd ]
    then

        if [ "$waveform_viewer" = "gtkwave" ]
        then
            if [ -f gtkwave.tcl ]
            then
                gtkwave dump.vcd --script gtkwave.tcl &
            else
                gtkwave dump.vcd &
            fi
        elif [ "$waveform_viewer" = "surfer" ]
        then
            if [ -f state.ron ]
            then
                surfer dump.vcd --state-file state.ron &
            else
                surfer dump.vcd &
            fi
        fi

    else
        printf "No dump.vcd file found\n"
        printf "Check that it's generated in testbench for this exercise\n\n"
    fi
}

#-----------------------------------------------------------------------------
# Main logic
#-----------------------------------------------------------------------------

while getopts ":lwsSt-:" opt
do
    case $opt in
        -)
            case $OPTARG in
                lint)
                    lint_code;;
                wave)
                    simulate_rtl
                    open_waveform;;
                synth_generic)
                    synthesize;;
                synth_asic)
                    synth_type="asic"
                    synthesize;;
                synth_asic_sta)
                    synth_type="asic_sta"
                    synthesize;;
                *)
                    printf "ERROR: Unknown option\n"
                    printf "Press enter\n"
                    read -r enter
                    exit 1
            esac;;
        l)
            lint_code;;
        w)
            simulate_rtl
            open_waveform;;
        s)
            synthesize;;
        S)
            synth_type="asic"
            synthesize;;
        t)
            synth_type="asic_sta"
            synthesize;;
        ?)
            printf "ERROR: Unknown option\n"
            printf "Press enter\n"
            # shellcheck disable=SC2034
            read -r enter
            exit 1;;
    esac
done

# If no options were passed - run sim by default
if [ $OPTIND -eq 1 ]
then
    simulate_rtl
fi
