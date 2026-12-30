# @description Installs Rockchip RK356x vendor multimedia userspace for the Orange Pi CM4 vendor image. Builds MPP from a pinned source commit and installs pinned RGA and RKNN runtime binaries with SHA256 verification. The extension skips non-CM4 boards and non-vendor branches.

# The upstream airockchip/librga repository ships headers and prebuilt binaries, not source. Use the BSP binary tested on CM4.
# Keep the source and checksums in one place so the image records exactly what was installed.
function rk356x_vendor_multimedia_is_target() {
	[[ "${RK356X_VENDOR_MULTIMEDIA:-yes}" == "yes" ]] || return 1
	[[ "${BOARD:-}" == "orangepi-cm4" ]] || return 1
	[[ "${BRANCH:-}" == vendor* ]] || return 1
	return 0
}

function rk356x_vendor_multimedia_fetch_binary() {
	local url="${1}" expected_sha="${2}" dest="${3}"
	local tmp=""

	if [[ -f "${dest}" ]] && printf '%s  %s\n' "${expected_sha}" "${dest}" | sha256sum --check --quiet - > /dev/null 2>&1; then
		return 0
	fi

	mkdir -p "$(dirname "${dest}")" || exit_with_error "rk356x-vendor-multimedia: cannot create $(dirname "${dest}")"
	tmp="$(mktemp "${dest}.XXXXXX")" || exit_with_error "rk356x-vendor-multimedia: mktemp failed for ${dest}"
	if ! run_host_command_logged curl -fsSL --connect-timeout 15 --max-time 180 --retry 3 -o "${tmp}" "${url}"; then
		rm -f "${tmp}" || true
		exit_with_error "rk356x-vendor-multimedia: download failed for ${url}"
	fi
	if ! printf '%s  %s\n' "${expected_sha}" "${tmp}" | sha256sum --check --quiet - > /dev/null 2>&1; then
		rm -f "${tmp}" || true
		exit_with_error "rk356x-vendor-multimedia: SHA256 mismatch for ${url}"
	fi
	mv -f "${tmp}" "${dest}" || exit_with_error "rk356x-vendor-multimedia: cannot install ${dest}"
}

function add_host_dependencies__rk356x_vendor_multimedia() {
	rk356x_vendor_multimedia_is_target || return 0
	EXTRA_BUILD_DEPS+=("build-tools::cmake" "cross-arm64::g++-aarch64-linux-gnu")
}

function extension_prepare_config__rk356x_vendor_multimedia() {
	rk356x_vendor_multimedia_is_target || return 0
	# RGA and RKNN runtime binaries link against libstdc++.
	add_packages_to_image libstdc++6
}

function post_family_tweaks__rk356x_vendor_multimedia() {
	rk356x_vendor_multimedia_is_target || return 0
	[[ -d "${SDCARD}/usr" ]] || exit_with_error "rk356x-vendor-multimedia: image rootfs is missing"

	local mpp_repo="https://github.com/rockchip-linux/mpp.git"
	local mpp_commit="9b56348cc61393c84662e6d6dd78feae67773a36"
	local bsp_commit="f0e224019fd856e801ad434c025cd2f5e1ff6df5"
	local rknn_sha="0ebc1b408f897863a91a1b9ed60f3838a801386c7b1ef7c54d55ead624cd8347"
	local rga_sha="82d870b93ea6c11c396edce363449b6069590c9603118b5e2718c7116d70609d"
	local rknn_url="${RKNN_RUNTIME_URL:-"https://raw.githubusercontent.com/orangepi-xunlong/orangepi-build/${bsp_commit}/external/packages/bsp/rk356x/usr/lib/librknnrt.so"}"
	local rga_url="${RGA_LIBRARY_URL:-"https://raw.githubusercontent.com/orangepi-xunlong/orangepi-build/${bsp_commit}/external/packages/bsp/rk356x/opt/rknn_yolov5_demo/lib/librga.so"}"
	local cache_dir="${SRC}/cache/rk356x-vendor-multimedia"
	local mpp_src="${SRC}/cache/sources/rockchip-mpp"
	local mpp_build_dir="${cache_dir}/mpp-${mpp_commit}"
	local mpp_stage_dir="${mpp_build_dir}/stage"
	local cc cxx
	local -a mpp_tools=(
		mpi_dec_test
		mpi_dec_mt_test
		mpi_dec_nt_test
		mpi_dec_multi_test
		mpi_enc_test
		mpi_enc_mt_test
		mpp_info_test
	)

	mkdir -p "${cache_dir}" || exit_with_error "rk356x-vendor-multimedia: cannot create ${cache_dir}"

	# MPP: build from the pinned source commit on the build host.
	if command -v aarch64-linux-gnu-gcc > /dev/null 2>&1; then
		cc="aarch64-linux-gnu-gcc"
		cxx="aarch64-linux-gnu-g++"
	elif [[ "$(uname -m)" == "aarch64" ]]; then
		cc="gcc"
		cxx="g++"
	else
		exit_with_error "rk356x-vendor-multimedia: aarch64-linux-gnu-g++ is required"
	fi
	command -v "${cxx}" > /dev/null 2>&1 || exit_with_error "rk356x-vendor-multimedia: missing ${cxx}"
	command -v cmake > /dev/null 2>&1 || exit_with_error "rk356x-vendor-multimedia: missing cmake"

	fetch_from_repo "${mpp_repo}" "rockchip-mpp" "commit:${mpp_commit}"
	[[ "$(git -C "${mpp_src}" rev-parse HEAD 2> /dev/null || true)" == "${mpp_commit}" ]] ||
		exit_with_error "rk356x-vendor-multimedia: MPP source is not at ${mpp_commit}"

	if [[ ! -f "${mpp_build_dir}/.built" || ! -x "${mpp_stage_dir}/usr/bin/mpi_enc_test" ]]; then
		rm -rf "${mpp_build_dir}" || exit_with_error "rk356x-vendor-multimedia: cannot clean ${mpp_build_dir}"
		mkdir -p "${mpp_build_dir}" || exit_with_error "rk356x-vendor-multimedia: cannot create ${mpp_build_dir}"
		run_host_command_logged cmake -S "${mpp_src}" -B "${mpp_build_dir}" \
			-DCMAKE_BUILD_TYPE=Release \
			-DCMAKE_SYSTEM_NAME=Linux \
			-DCMAKE_SYSTEM_PROCESSOR=aarch64 \
			-DCMAKE_C_COMPILER="${cc}" \
			-DCMAKE_CXX_COMPILER="${cxx}" \
			-DCMAKE_INSTALL_PREFIX=/usr \
			-DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu \
			-DBUILD_TEST=ON ||
			exit_with_error "rk356x-vendor-multimedia: MPP CMake configure failed"
		run_host_command_logged cmake --build "${mpp_build_dir}" --parallel "$(nproc)" ||
			exit_with_error "rk356x-vendor-multimedia: MPP build failed"
		rm -rf "${mpp_stage_dir}" || exit_with_error "rk356x-vendor-multimedia: cannot clean ${mpp_stage_dir}"
		run_host_command_logged env DESTDIR="${mpp_stage_dir}" cmake --install "${mpp_build_dir}" ||
			exit_with_error "rk356x-vendor-multimedia: MPP install to staging failed"
		touch "${mpp_build_dir}/.built" || exit_with_error "rk356x-vendor-multimedia: cannot mark MPP build"
	fi

	# Fetch prebuilt RGA and RKNN runtime files. Verify every copy against the pinned SHA256.
	rk356x_vendor_multimedia_fetch_binary "${rga_url}" "${rga_sha}" "${cache_dir}/librga.so"
	rk356x_vendor_multimedia_fetch_binary "${rknn_url}" "${rknn_sha}" "${cache_dir}/librknnrt.so"

	local libdir="${SDCARD}/usr/lib/aarch64-linux-gnu"
	install -d "${libdir}" "${SDCARD}/usr/include/rockchip" \
		"${libdir}/pkgconfig" "${SDCARD}/usr/bin" \
		"${SDCARD}/usr/share/doc/rk356x-vendor-multimedia" ||
		exit_with_error "rk356x-vendor-multimedia: cannot create image directories"

	run_host_command_logged cp -a "${mpp_stage_dir}/usr/include/rockchip/." "${SDCARD}/usr/include/rockchip/"
	run_host_command_logged cp -a "${mpp_stage_dir}/usr/lib/aarch64-linux-gnu"/librockchip_mpp.so* "${libdir}/"
	run_host_command_logged cp -a "${mpp_stage_dir}/usr/lib/aarch64-linux-gnu"/librockchip_vpu.so* "${libdir}/"
	run_host_command_logged cp -a "${mpp_stage_dir}/usr/lib/aarch64-linux-gnu/pkgconfig"/rockchip_*.pc "${libdir}/pkgconfig/"
	for tool in "${mpp_tools[@]}"; do
		[[ -x "${mpp_stage_dir}/usr/bin/${tool}" ]] ||
			exit_with_error "rk356x-vendor-multimedia: missing MPP tool ${tool}"
		install -m 0755 "${mpp_stage_dir}/usr/bin/${tool}" "${SDCARD}/usr/bin/${tool}" ||
			exit_with_error "rk356x-vendor-multimedia: cannot install ${tool}"
	done

	install -m 0644 "${cache_dir}/librga.so" "${libdir}/librga.so" ||
		exit_with_error "rk356x-vendor-multimedia: cannot install librga.so"
	install -m 0644 "${cache_dir}/librknnrt.so" "${libdir}/librknnrt.so" ||
		exit_with_error "rk356x-vendor-multimedia: cannot install librknnrt.so"
	ln -sfn librknnrt.so "${libdir}/librknn_api.so" ||
		exit_with_error "rk356x-vendor-multimedia: cannot create librknn_api.so symlink"

	cat > "${SDCARD}/usr/share/doc/rk356x-vendor-multimedia/versions" <<- EOF
		MPP source: ${mpp_repo}
		MPP commit: ${mpp_commit}
		RGA binary: ${rga_url}
		RGA SHA256: ${rga_sha}
		RKNN runtime: ${rknn_url}
		RKNN SHA256: ${rknn_sha}
	EOF

	chroot_sdcard ldconfig || exit_with_error "rk356x-vendor-multimedia: ldconfig failed"
	[[ -f "${libdir}/librknnrt.so" && -L "${libdir}/librknn_api.so" && -f "${libdir}/librga.so" ]] ||
		exit_with_error "rk356x-vendor-multimedia: installed libraries are incomplete"
	[[ -x "${SDCARD}/usr/bin/mpi_dec_test" && -x "${SDCARD}/usr/bin/mpi_enc_test" ]] ||
		exit_with_error "rk356x-vendor-multimedia: installed MPP tools are incomplete"

	display_alert "${EXTENSION}" "Installed MPP ${mpp_commit}, RGA, RKNN runtime" "info"
	return 0
}
