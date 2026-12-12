# Copyright 2019-2022 CERN and copyright holders of ALICE O2.
# See https://alice-o2.web.cern.ch/copyright for details of the copyright holders.
# All rights not expressly granted are reserved.
#
# This software is distributed under the terms of the GNU General Public
# License v3 (GPL Version 3), copied verbatim in the file "COPYING".
#
# In applying this license CERN does not waive the privileges and immunities
# granted to it by virtue of its status as an Intergovernmental Organization
# or submit itself to any jurisdiction.

## \author Gvozden Nešković, Frankfurt Institute for Advanced Studies and Goethe University Frankfurt
## \brief  build jemalloc dependency

#--- EXTERNAL PROJECTS  --------------------------------------------------------------
include(ExternalProject)

# Make: $(MAKE) joins the jobserver of the parent make. Ninja has no jobserver, so give jemalloc's make its own -j.
if(CMAKE_GENERATOR MATCHES "Makefiles")
  set(jemalloc_BUILD_COMMAND $(MAKE))
else()
  include(ProcessorCount)
  ProcessorCount(jemalloc_NPROC)
  if(jemalloc_NPROC EQUAL 0)
    set(jemalloc_NPROC 1)
  endif()
  set(jemalloc_BUILD_COMMAND make -j${jemalloc_NPROC})
endif()

ExternalProject_Add(jemalloc
  GIT_REPOSITORY "https://github.com/jemalloc/jemalloc.git"
  GIT_TAG "5.3.0"

  GIT_SHALLOW TRUE
  GIT_PROGRESS TRUE

  UPDATE_COMMAND ""
  # GCC 16's libstdc++ no longer declares std::__throw_bad_alloc through <new>: use the standard throw,
  # as upstream did after 5.3.0 (jemalloc 1a15fe33a, in 5.4.0)
  PATCH_COMMAND sed -i "s/std::__throw_bad_alloc();/throw std::bad_alloc();/" src/jemalloc_cpp.cpp

  SOURCE_DIR "${CMAKE_BINARY_DIR}/3rdparty/jemalloc"

  BUILD_IN_SOURCE 1
  BUILD_BYPRODUCTS ${CMAKE_BINARY_DIR}/jemalloc/lib/libjemalloc.a ${CMAKE_BINARY_DIR}/jemalloc/lib/libjemalloc_pic.a

  CONFIGURE_COMMAND ./autogen.sh
    COMMAND ./configure --disable-shared
                        --disable-doc
                        --prefix=${CMAKE_BINARY_DIR}/jemalloc
                        --with-malloc-conf=abort_conf:true,background_thread:true,metadata_thp:auto,dirty_decay_ms:300000,muzzy_decay_ms:300000
                        "CFLAGS=${CMAKE_C_FLAGS} -Wno-missing-attributes"

  BUILD_COMMAND ${jemalloc_BUILD_COMMAND}
  # TODO: -j1 is a workaround for GH-39628: [C++] Use -j1 for cmake >= 3.28
  # Similar solution in Apache Arrow: https://github.com/apache/arrow/pull/39629
  INSTALL_COMMAND make install -j1

  LOG_DOWNLOAD True
  LOG_UPDATE True
  LOG_INSTALL True
  LOG_OUTPUT_ON_FAILURE True
)

set(jemalloc_INCLUDE_DIRS ${CMAKE_CURRENT_BINARY_DIR}/jemalloc/include)

add_library(jemalloc_STATIC STATIC IMPORTED)
set_property(TARGET jemalloc_STATIC PROPERTY IMPORTED_LOCATION ${CMAKE_BINARY_DIR}/jemalloc/lib/libjemalloc.a)
add_dependencies(jemalloc_STATIC jemalloc)

add_library(jemalloc_STATIC_PIC STATIC IMPORTED)
set_property(TARGET jemalloc_STATIC_PIC PROPERTY IMPORTED_LOCATION ${CMAKE_BINARY_DIR}/jemalloc/lib/libjemalloc_pic.a)
add_dependencies(jemalloc_STATIC_PIC jemalloc)

if (!APPLE)
  link_libraries(-Wl,--no-as-needed)
endif(!APPLE)

link_libraries(dl ${jemalloc_STATIC_PIC})
