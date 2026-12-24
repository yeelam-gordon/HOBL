# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

function(hobl_check_build_space root minimum_kib)
    if(CMAKE_HOST_WIN32)
        cmake_path(NATIVE_PATH root NORMALIZE native_root)
        execute_process(COMMAND "${CMAKE_COMMAND}" -E env "HOBL_OPENCV_SPACE_ROOT=${native_root}"
            pwsh -NoProfile -NonInteractive -Command
            "$ErrorActionPreference='Stop'; $vol=@(Get-Volume -FilePath $env:HOBL_OPENCV_SPACE_ROOT); if ($vol.Count -ne 1 -or $null -eq $vol[0].SizeRemaining) { throw 'No unique free-space reading' }; [math]::Floor($vol[0].SizeRemaining / 1KB)"
            RESULT_VARIABLE status OUTPUT_VARIABLE available OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE detail)
    else()
        execute_process(COMMAND "${CMAKE_COMMAND}" -E env LC_ALL=C df -Pk "${root}"
            RESULT_VARIABLE status OUTPUT_VARIABLE info OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE detail)
        if(info MATCHES "\n[^\r\n]+[ \t]+[0-9]+[ \t]+[0-9]+[ \t]+([0-9]+)[ \t]+[0-9]+%[ \t]+")
            set(available "${CMAKE_MATCH_1}")
        endif()
    endif()
    if(NOT status STREQUAL "0" OR NOT available MATCHES "^[0-9]+$")
        message(FATAL_ERROR "Cannot determine OpenCV workspace free space at ${root}: ${detail}")
    endif()
    if(available LESS minimum_kib)
        message(FATAL_ERROR "Insufficient OpenCV workspace free space at ${root}: ${available} KiB available, ${minimum_kib} KiB required. Free space and retry.")
    endif()
endfunction()

# Prefer the stable configuration path, but never reconfigure an existing tree:
# it may belong to a failed, retained or still-running attempt.
function(hobl_reserve_build base)
    file(LOCK "${WORK_ROOT}/.build-allocation.lock" GUARD FUNCTION TIMEOUT 30)
    if(CMAKE_HOST_WIN32)
        cmake_path(NATIVE_PATH WORK_ROOT NORMALIZE native_root)
        execute_process(COMMAND "${CMAKE_COMMAND}" -E env "HOBL_OPENCV_SPACE_ROOT=${native_root}"
            pwsh -NoProfile -NonInteractive -Command
            "$ErrorActionPreference='Stop'; @(Get-ChildItem -LiteralPath $env:HOBL_OPENCV_SPACE_ROOT -Force | Where-Object Name -CMatch '^b-[0-9a-f]{16}$').Count"
            RESULT_VARIABLE status OUTPUT_VARIABLE build_count OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE detail)
    else()
        execute_process(COMMAND /bin/sh -c
            "cd \"$1\" || exit 1; count=0; for entry in b-*; do case \"$entry\" in b-*[!0-9a-f]*) continue;; esac; if [ \"\${#entry}\" -eq 18 ]; then count=$((count+1)); fi; done; printf '%s\\n' \"$count\""
            sh "${WORK_ROOT}"
            RESULT_VARIABLE status OUTPUT_VARIABLE build_count OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE detail)
    endif()
    if(NOT status STREQUAL "0" OR NOT build_count MATCHES "^[0-9]+$")
        message(FATAL_ERROR "Cannot count OpenCV build slots at ${WORK_ROOT}: ${detail}")
    endif()
    if(build_count GREATER_EQUAL 8)
        message(FATAL_ERROR "OpenCV workspace ${WORK_ROOT} has ${build_count} build slots (limit: 8). Archive or clean up completed builds before retrying. No existing files were removed.")
    endif()
    set(slot "${base}")
    set(index 0)
    while(EXISTS "${WORK_ROOT}/b-${slot}" OR IS_SYMLINK "${WORK_ROOT}/b-${slot}")
        math(EXPR index "${index}+1")
        string(SHA256 alternate "${base}:${index}")
        string(SUBSTRING "${alternate}" 0 16 slot)
    endwhile()
    set(dir "${WORK_ROOT}/b-${slot}")
    file(MAKE_DIRECTORY "${dir}")
    string(RANDOM LENGTH 32 ALPHABET 0123456789abcdef nonce)
    string(TIMESTAMP now "%s%f" UTC)
    string(SHA256 digest "${now}:${slot}:${nonce}")
    string(SUBSTRING "${digest}" 0 32 owner)
    file(WRITE "${dir}/.hobl-opencv-owner" "${owner}")
    set(key "${slot}" PARENT_SCOPE)
    set(build_owner "${owner}" PARENT_SCOPE)
endfunction()
