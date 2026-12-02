#include "testfilterplugin.h"

#include "document.h"
#include "meshfilterpluginmanager.h"
#include "vcgmesh.h"
#include <wrap/io_trimesh/io_mask.h>
#include <vcg/complex/algorithms/create/platonic.h>
#include <vcg/complex/algorithms/update/bounding.h>
#include <vcg/complex/algorithms/update/normal.h>
#include <algorithm>
#include <memory>

namespace {
    constexpr QLatin1StringView kFilterCreateSuperEllipsoid("create_super_ellipsoid");
}

QString TestFilterPlugin::pluginId() const
{
    return QStringLiteral("meshlab2.filter.test");
}

QString TestFilterPlugin::name() const
{
    return QObject::tr("Test Filter");
}

MeshFilterRunResult TestFilterPlugin::runFilter(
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

    return { false, false, QObject::tr("Unknown filter id: %1").arg(filterId) };
}

void registerTestFilterPlugin(MeshFilterPluginManager &pluginManager)
{
    pluginManager.registerPlugin(std::make_unique<TestFilterPlugin>());
}
