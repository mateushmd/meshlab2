#include "openvdbfilterplugin.h"

#include "document.h"
#include "meshfilterpluginmanager.h"
#include "vcgmesh.h"
#include <wrap/io_trimesh/io_mask.h>
#include <vcg/complex/algorithms/create/platonic.h>
#include <vcg/complex/algorithms/update/bounding.h>
#include <vcg/complex/algorithms/update/normal.h>
#include <Eigen/Core>
#include <igl/fast_winding_number.h>
#include <openvdb/openvdb.h>
#include <openvdb/tools/MeshToVolume.h>
#include <openvdb/util/NullInterrupter.h>
#include <openvdb/tools/VolumeToMesh.h>
#include <algorithm>
#include <cmath>
#include <memory>
#include <vector>

namespace {
    constexpr QLatin1StringView kFilterCreateSuperEllipsoid("create_super_ellipsoid");
    constexpr QLatin1StringView kFilterVolumetricResampling("remesh_uniformly_by_volumetric_resampling_openvdb");
}

QString OpenVDBFilterPlugin::pluginId() const
{
    return QStringLiteral("meshlab2.filter.openvdb");
}

QString OpenVDBFilterPlugin::name() const
{
    return QObject::tr("OpenVDB Filter");
}

MeshFilterRunResult OpenVDBFilterPlugin::runFilter(
    const QString &filterId,
    const FilterParams &params,
    Document &doc) const
{
    if (filterId == QString::fromLatin1(kFilterCreateSuperEllipsoid)) {
        const int resolution = std::clamp(params.getInt(QStringLiteral("resolution")), 8, 256);

        VCGMesh generatedMesh;
        {
            VCGMeshFFAdjScope ffAdj(generatedMesh);
            vcg::tri::SuperEllipsoid<VCGMesh>(generatedMesh, 2.0f, 2.0f, 2.0f, resolution / 2, resolution);
        }

        if (generatedMesh.VN() <= 0 || generatedMesh.FN() <= 0) {
            return { false, false, QObject::tr("Super ellipsoid generation produced an empty mesh.") };
        }

        vcg::tri::UpdateBounding<VCGMesh>::Box(generatedMesh);
        vcg::tri::UpdateNormal<VCGMesh>::PerVertexNormalizedPerFaceNormalized(generatedMesh);

        const int ioMask =
            vcg::tri::io::Mask::IOM_VERTNORMAL
            | vcg::tri::io::Mask::IOM_FACENORMAL;
        const int newIndex = doc.addMesh(generatedMesh, {}, ioMask);
        if (newIndex < 0)
            return { false, false, QObject::tr("Failed to add generated super ellipsoid to document.") };

        MeshFilterRunResult result;
        result.success = true;
        result.documentModified = true;
        result.newMeshIndices = { newIndex };
        result.infoMessages = {
            QObject::tr("Generated '%1' at resolution %2 (%3 vertices, %4 faces)")
                .arg(doc.mesh(newIndex).name)
                .arg(resolution)
                .arg(doc.mesh(newIndex).mesh.VN())
                .arg(doc.mesh(newIndex).mesh.FN())
        };
        return result;
    }

    if (filterId == QString::fromLatin1(kFilterVolumetricResampling)) {
        const int meshIndex = doc.currentMeshIndex();
        if (meshIndex < 0 || meshIndex >= doc.meshCount())
            return { false, false, QObject::tr("No current mesh selected.") };
        const VCGMesh &source = doc.mesh(meshIndex).mesh;
        if (source.FN() <= 0)
            return { false, false, QObject::tr("Volumetric resampling requires faces.") };

        const double cellSize = params.getDouble(QStringLiteral("CellSize"));
        if (!(cellSize > 0.0))
            return { false, false, QObject::tr("Precision must be greater than zero.") };
        const double offset = params.getDouble(QStringLiteral("Offset"));
        const bool absDist = params.getBool(QStringLiteral("absDist"));
        if (absDist && !(offset > 0.0))
            return { false, false, QObject::tr("Absolute distance needs a positive offset: the unsigned field is zero only on the surface itself.") };
        const double adaptivity = std::clamp(params.getDouble(QStringLiteral("adaptivity")), 0.0, 1.0);

        std::vector<openvdb::Vec3s> points;
        std::vector<int> pointIndex(source.vert.size(), -1);
        for (size_t i = 0; i < source.vert.size(); ++i) {
            if (source.vert[i].IsD())
                continue;
            const auto &p = source.vert[i].cP();
            pointIndex[i] = int(points.size());
            points.emplace_back(float(p[0]), float(p[1]), float(p[2]));
        }
        std::vector<openvdb::Vec3I> triangles;
        triangles.reserve(source.FN());
        for (const VCGFace &face : source.face) {
            if (face.IsD())
                continue;
            triangles.emplace_back(
                pointIndex[vcg::tri::Index(source, face.cV(0))],
                pointIndex[vcg::tri::Index(source, face.cV(1))],
                pointIndex[vcg::tri::Index(source, face.cV(2))]);
        }

        openvdb::initialize();
        const openvdb::math::Transform::Ptr transform =
            openvdb::math::Transform::createLinearTransform(cellSize);
        const float bandWidth = float(std::max(3.0, std::abs(offset) / cellSize + 2.0));
        openvdb::FloatGrid::Ptr grid;
        if (absDist) {
            grid = openvdb::tools::meshToUnsignedDistanceField<openvdb::FloatGrid>(
                *transform, points, triangles, std::vector<openvdb::Vec4I>(), bandWidth);
        } else {
            Eigen::MatrixXf V(points.size(), 3);
            for (size_t i = 0; i < points.size(); ++i)
                V.row(i) << points[i].x(), points[i].y(), points[i].z();
            Eigen::MatrixXi F(triangles.size(), 3);
            for (size_t i = 0; i < triangles.size(); ++i)
                F.row(i) << int(triangles[i][0]), int(triangles[i][1]), int(triangles[i][2]);
            igl::FastWindingNumberBVH windingTree;
            igl::fast_winding_number(V, F, 2, windingTree);

            std::vector<openvdb::Vec3s> indexPoints(points.size());
            for (size_t i = 0; i < points.size(); ++i)
                indexPoints[i] = openvdb::Vec3s(transform->worldToIndex(points[i]));
            const openvdb::tools::QuadAndTriangleDataAdapter<openvdb::Vec3s, openvdb::Vec3I>
                adapter(indexPoints, triangles);

            const auto inside = [&windingTree, &transform](const openvdb::Coord &ijk) {
                const openvdb::Vec3d p = transform->indexToWorld(ijk);
                const Eigen::RowVector3f q(float(p.x()), float(p.y()), float(p.z()));
                return igl::fast_winding_number(windingTree, 2.0f, q) > 0.5f;
            };
            openvdb::util::NullInterrupter interrupter;
            grid = openvdb::tools::meshToVolume<openvdb::FloatGrid>(
                interrupter, adapter, *transform, bandWidth, bandWidth, 0, nullptr,
                inside, openvdb::tools::EVAL_EVERY_VOXEL);
        }

        std::vector<openvdb::Vec3s> outPoints;
        std::vector<openvdb::Vec3I> outTriangles;
        std::vector<openvdb::Vec4I> outQuads;
        openvdb::tools::volumeToMesh(*grid, outPoints, outTriangles, outQuads, offset, adaptivity);
        if (outPoints.empty() || (outTriangles.empty() && outQuads.empty()))
            return { false, false, QObject::tr("Volumetric resampling produced an empty mesh: the offset may be beyond the mesh, or the precision too coarse for it.") };

        const bool reverse = grid->getGridClass() == openvdb::GRID_LEVEL_SET;
        VCGMesh output;
        vcg::tri::Allocator<VCGMesh>::AddVertices(output, outPoints.size());
        for (size_t i = 0; i < outPoints.size(); ++i)
            output.vert[i].P() = vcg::Point3f(outPoints[i].x(), outPoints[i].y(), outPoints[i].z());
        auto addFace = [&output, reverse](unsigned a, unsigned b, unsigned c) {
            if (reverse)
                std::swap(b, c);
            vcg::tri::Allocator<VCGMesh>::AddFace(output, &output.vert[a], &output.vert[b], &output.vert[c]);
        };
        for (const openvdb::Vec3I &t : outTriangles)
            addFace(t[0], t[1], t[2]);
        for (const openvdb::Vec4I &q : outQuads) {
            addFace(q[0], q[1], q[2]);
            addFace(q[0], q[2], q[3]);
        }

        vcg::tri::UpdateBounding<VCGMesh>::Box(output);
        vcg::tri::UpdateNormal<VCGMesh>::PerVertexNormalizedPerFaceNormalized(output);

        const int newIndex = doc.addMesh(output, {}, vcg::tri::io::Mask::IOM_VERTNORMAL);
        if (newIndex < 0)
            return { false, false, QObject::tr("Failed to add the resampled mesh to the document.") };
        doc.setMeshTransform(newIndex, doc.meshTransform(meshIndex), QString());

        MeshFilterRunResult result;
        result.success = true;
        result.documentModified = true;
        result.newMeshIndices = { newIndex };
        result.infoMessages = {
            QObject::tr("Generated uniform resampled mesh with %1 vertices and %2 faces.")
                .arg(output.VN())
                .arg(output.FN())
        };
        return result;
    }

    return { false, false, QObject::tr("Unknown filter id: %1").arg(filterId) };
}

void registerOpenVDBFilterPlugin(MeshFilterPluginManager &pluginManager)
{
    pluginManager.registerPlugin(std::make_unique<OpenVDBFilterPlugin>());
}
