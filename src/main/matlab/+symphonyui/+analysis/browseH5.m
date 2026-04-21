function fig = browseH5(path)
%BROWSEH5 Open a uifigure-based browser for a Symphony .h5 experiment.
%
%   symphonyui.analysis.browseH5() prompts for a file.
%   symphonyui.analysis.browseH5(path) opens the given file.
%
%   The browser uses MATLAB's uifigure/uitree components and does not rely
%   on the Symphony.Core .NET assemblies or deprecated Java Swing, so it
%   runs on macOS and Linux.

    if nargin < 1 || isempty(path)
        [name, folder] = uigetfile({'*.h5', 'Symphony experiment (*.h5)'}, ...
            'Open Symphony experiment');
        if isequal(name, 0)
            fig = [];
            return;
        end
        path = fullfile(folder, name);
    end
    path = char(path);

    if ~exist(path, 'file')
        error('symphonyui:analysis:browseH5:FileNotFound', ...
            'File does not exist: %s', path);
    end

    fig = uifigure('Name', ['Symphony offline browser - ' path], ...
        'Position', [100 100 1100 680]);

    grid = uigridlayout(fig, [1 2]);
    grid.ColumnWidth = {380, '1x'};
    grid.RowHeight = {'1x'};

    tree = uitree(grid, 'SelectionChangedFcn', @(src, evt)onSelect(src, evt));

    right = uigridlayout(grid, [2 1]);
    right.RowHeight = {'1x', 180};
    right.ColumnWidth = {'1x'};

    infoArea = uitextarea(right, 'Editable', 'off', 'FontName', 'Menlo');
    axesPanel = uipanel(right, 'Title', 'Data preview');
    axesGrid = uigridlayout(axesPanel, [1 1]);
    axesGrid.RowHeight = {'1x'};
    axesGrid.ColumnWidth = {'1x'};
    ax = uiaxes(axesGrid);

    state = struct();
    state.path = path;
    state.data = symphonyui.analysis.loadH5(path, 'LoadData', false);
    state.infoArea = infoArea;
    state.ax = ax;
    fig.UserData = state;

    populateTree(tree, state.data);
end

function populateTree(tree, data)
    root = uitreenode(tree, 'Text', 'experiment', 'NodeData', data.experiment);
    addChildrenForStruct(root, data.experiment);
    expand(root);
end

function addChildrenForStruct(parent, s)
    if ~isstruct(s)
        return;
    end
    fields = fieldnames(s);
    for i = 1:numel(fields)
        f = fields{i};
        value = s.(f);
        if isstruct(value)
            if isscalar(value)
                node = uitreenode(parent, 'Text', f, 'NodeData', value);
                if hasInterestingChildren(value)
                    addChildrenForStruct(node, value);
                end
            else
                group = uitreenode(parent, 'Text', sprintf('%s [%d]', f, numel(value)), 'NodeData', value);
                for k = 1:numel(value)
                    child = value(k);
                    label = entityLabel(child, k);
                    item = uitreenode(group, 'Text', label, 'NodeData', child);
                    if hasInterestingChildren(child)
                        addChildrenForStruct(item, child);
                    end
                end
            end
        end
    end
end

function b = hasInterestingChildren(s)
    b = false;
    if ~isstruct(s) || ~isscalar(s)
        return;
    end
    fields = fieldnames(s);
    skip = {'name', 'path', 'attributes', 'notes', 'keywords', 'properties'};
    for i = 1:numel(fields)
        if ismember(fields{i}, skip)
            continue;
        end
        v = s.(fields{i});
        if isstruct(v)
            b = true;
            return;
        end
    end
end

function label = entityLabel(s, index)
    label = sprintf('#%d', index);
    if isstruct(s) && isfield(s, 'attributes')
        attrs = s.attributes;
        if isstruct(attrs)
            for field = {'label', 'name', 'protocolID', 'uuid'}
                if isfield(attrs, field{1})
                    value = attrs.(field{1});
                    if iscell(value) && ~isempty(value)
                        value = value{1};
                    end
                    label = sprintf('%s - %s', label, char(string(value)));
                    return;
                end
            end
        end
    end
    if isstruct(s) && isfield(s, 'name') && ~isempty(s.name)
        label = sprintf('%s - %s', label, s.name);
    end
end

function onSelect(tree, ~)
    selected = tree.SelectedNodes;
    if isempty(selected)
        return;
    end
    node = selected(1);
    state = ancestor(tree, 'figure').UserData;
    describe(state.infoArea, node.NodeData);
    preview(state, node.NodeData);
end

function describe(infoArea, value)
    lines = {};
    try
        if isstruct(value) && isscalar(value)
            if isfield(value, 'path') && ischar(value.path) && ~isempty(value.path)
                lines{end+1} = sprintf('path: %s', value.path); %#ok<AGROW>
            end
            if isfield(value, 'attributes') && isstruct(value.attributes)
                lines{end+1} = 'attributes:'; %#ok<AGROW>
                lines = appendStruct(lines, value.attributes, '  ');
            end
            if isfield(value, 'properties') && isa(value.properties, 'containers.Map')
                lines{end+1} = 'properties:'; %#ok<AGROW>
                keys = value.properties.keys;
                for i = 1:numel(keys)
                    v = value.properties(keys{i});
                    lines{end+1} = sprintf('  %s = %s', keys{i}, toString(v)); %#ok<AGROW>
                end
            end
            if isfield(value, 'keywords') && iscell(value.keywords)
                lines{end+1} = sprintf('keywords: %s', strjoin(value.keywords, ', ')); %#ok<AGROW>
            end
            if isfield(value, 'notes') && isstruct(value.notes) && ~isempty(value.notes) ...
                    && all(isfield(value.notes, {'time', 'text'}))
                lines{end+1} = 'notes:'; %#ok<AGROW>
                for i = 1:numel(value.notes)
                    lines{end+1} = sprintf('  [%s] %s', ...
                        toString(value.notes(i).time), value.notes(i).text); %#ok<AGROW>
                end
            end
        elseif isstruct(value)
            lines{end+1} = sprintf('%d-element entity array', numel(value));
        else
            lines{end+1} = toString(value);
        end
    catch x
        lines{end+1} = sprintf('(describe failed: %s)', x.message); %#ok<AGROW>
    end

    if isempty(lines)
        lines = {'(no inspectable metadata)'};
    end
    infoArea.Value = lines;
end

function lines = appendStruct(lines, s, indent)
    fields = fieldnames(s);
    for i = 1:numel(fields)
        lines{end+1} = sprintf('%s%s: %s', indent, fields{i}, toString(s.(fields{i}))); %#ok<AGROW>
    end
end

function preview(state, value)
    cla(state.ax);
    if ~isstruct(value) || ~isscalar(value)
        return;
    end

    data = pickSamples(value);
    if isempty(data)
        title(state.ax, '');
        return;
    end

    % Reload this specific dataset with data enabled. We held back sample
    % arrays during tree build to keep things responsive.
    if isfield(value, 'path') && ~isempty(value.path)
        try
            samples = h5read(state.path, value.path);
            if isstruct(samples) && isfield(samples, 'quantity')
                samples = samples.quantity;
            end
            data = samples;
        catch
            % fall back to placeholder
        end
    end

    if isnumeric(data)
        plot(state.ax, double(data(:)));
        xlabel(state.ax, 'sample');
        ylabel(state.ax, 'amplitude');
        title(state.ax, value.name);
    end
end

function d = pickSamples(value)
    d = [];
    if isfield(value, 'data') && isnumeric(value.data)
        d = value.data;
    elseif isfield(value, 'data') && isstruct(value.data) && isfield(value.data, 'quantity')
        d = value.data.quantity;
    end
end

function s = toString(v)
    try
        if ischar(v)
            s = v;
        elseif isstring(v)
            s = char(v);
        elseif isdatetime(v)
            s = char(v);
        elseif isnumeric(v) && isscalar(v)
            s = num2str(v);
        elseif isnumeric(v)
            s = sprintf('<%s %s>', class(v), mat2str(size(v)));
        elseif islogical(v)
            s = mat2str(v);
        elseif iscell(v)
            s = sprintf('<cell %s>', mat2str(size(v)));
        elseif isstruct(v)
            s = sprintf('<struct %s>', mat2str(size(v)));
        else
            s = class(v);
        end
    catch
        s = '<unprintable>';
    end
end
