function main()
    import symphonyui.app.*;
    import symphonyui.infra.*;

    % The MATLAB javacomponent function is deprecated but still functional in
    % R2024b. Silence the chatty warnings that appbox.BusyView/Label emit.
    suppressLegacyWarnings();

    % Symphony's acquisition stack requires the Symphony.Core .NET Framework
    % assemblies, which only load on Windows MATLAB. On macOS/Linux we can
    % still provide offline H5 data analysis, so route the user there instead
    % of crashing partway through the normal startup.
    if ~ispc
        runOfflineMode();
        return;
    end

    uix.tracking('off');

    busy = appbox.BusyPresenter('Starting...');
    busy.go();
    deleteBusy = onCleanup(@()delete(busy));

    % MATLAB cannot remove .NET assemblies from the path so only update if this is the first run in the session.
    if isempty(which('Symphony.Core.SymphonyFramework'))
        updater = appbox.GitHubUpdater();
        isUpdate = updater.checkForUpdates(App.owner, App.repo, struct('name', App.name, 'version', App.version));
        if isUpdate
            p = appbox.UpdatePresenter(updater);
            p.goWaitStop();
            info = p.result;
            if ~isempty(info)
                matlab.apputil.run(info.id);
                return;
            end
        end
    end

    addDotNetAssemblies({'Symphony.Core.dll'});
    addJavaJars({'UIExtrasComboBox.jar', 'UIExtrasTable.jar', 'UIExtrasTable2.jar', 'UIExtrasTree.jar', 'UIExtrasPropertyGrid.jar'});

    options = symphonyui.app.Options.getDefault();
    presets = symphonyui.app.Presets.getDefault();

    try
        run(options.startupFile());
    catch x
        warning(['Failed to run startup file: ', x.message]);
    end

    Symphony.Core.Logging.ConfigureLogging(options.loggingConfigurationFile(), options.loggingLogDirectory());

    session = Session(options, presets);
    persistorFactory = PersistorFactory();
    classRepository = ClassRepository(options.searchPath, options.searchPathExclude);

    documentationService = DocumentationService(session, persistorFactory, classRepository);
    acquisitionService = AcquisitionService(session, classRepository);
    configurationService = ConfigurationService(session, classRepository);
    moduleService = ModuleService(session, classRepository, documentationService, acquisitionService, configurationService);

    presenter = symphonyui.ui.presenters.MainPresenter(documentationService, acquisitionService, configurationService, moduleService);
    addlistener(presenter, 'Stopped', @(h,d)session.close());
    addlistener(presenter, 'Stopped', @(h,d)run(options.cleanupFile()));

    delete(busy);
    presenter.showInitializeRig();

    protocols = acquisitionService.getAvailableProtocols();
    [~, i] = sort(appbox.class2display(protocols));
    protocols = protocols(i);
    if numel(protocols) > 0
        presenter.selectProtocol(protocols{1});
    end

    presenter.go();
end

function suppressLegacyWarnings()
    warning('off', 'MATLAB:ui:javacomponent:FunctionToBeRemoved');
    warning('off', 'MATLAB:ui:javaframe:PropertyToBeRemoved');
    warning('off', 'MATLAB:ui:javaframe:MethodToBeRemoved');
    warning('off', 'MATLAB:ui:javacomponent:JavaComponentToBeRemoved');
end

function runOfflineMode()
    fprintf(['\n' ...
        '=== Symphony offline mode (macOS/Linux) ===\n' ...
        'Symphony''s acquisition stack depends on .NET Framework assemblies\n' ...
        'that only load on Windows MATLAB. The full Data Manager UI is not\n' ...
        'available on this platform.\n\n' ...
        'To analyze existing Symphony .h5 files on macOS/Linux, use the\n' ...
        'pure-MATLAB offline analyzer:\n\n' ...
        '    >> data = symphonyui.analysis.loadH5(''/path/to/experiment.h5'');\n' ...
        '    >> symphonyui.analysis.browseH5(''/path/to/experiment.h5'');\n\n' ...
        'Or from the repo root:\n\n' ...
        '    >> analyze(''/path/to/experiment.h5'')\n\n' ...
        'Launching the file browser now.\n' ...
        '============================================\n\n']);

    try
        symphonyui.analysis.browseH5();
    catch x
        warning('Failed to launch offline browser: %s', x.message);
    end
end

function addDotNetAssemblies(asms)
    for i = 1:numel(asms)
        path = which(asms{i});
        if isempty(path)
            error(['Cannot find ' asms{i} ' on the matlab path']);
        end
        NET.addAssembly(path);
    end
end

function addJavaJars(jars)
    for i = 1:numel(jars)
        path = which(jars{i});
        if isempty(path)
            error(['Cannot find ' jars{i} ' on the matlab path']);
        end
        if ~any(strcmpi(javaclasspath, path))
            javaaddpath(path);
        end
    end
end
