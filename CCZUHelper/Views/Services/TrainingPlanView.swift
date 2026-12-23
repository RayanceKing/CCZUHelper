//
//  TrainingPlanView.swift
//  CCZUHelper
//
//  Created by rayanceking on 2025/12/6.
//

import SwiftUI
import CCZUKit

/// 培养方案视图
struct TrainingPlanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.serviceEmbeddedNavigation) private var serviceEmbeddedNavigation
    @Environment(AppSettings.self) private var settings
    
    @State private var planData: TrainingPlan?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedSemester: Int = 1
    
    var body: some View {
        NavigationStack {
            Group {
                if isLoading && planData == nil {
                    ProgressView("common.loading".localized)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = errorMessage, planData == nil {
                    TeachingErrorPage(title: "training_plan.loading_failed".localized, message: error) {
                        Task { await loadTrainingPlan() }
                    }
                } else if let plan = planData {
                    List {
                        // 专业信息概览
                        Section {
                            TrainingPlanInfoRow(label: "training_plan.major".localized, value: plan.majorName)
                            TrainingPlanInfoRow(label: "training_plan.duration".localized, value: String(format: "training_plan.years_format".localized, plan.durationYears))
                            TrainingPlanInfoRow(label: "training_plan.total_credits".localized, value: String(format: "training_plan.credits_format".localized, plan.totalCredits))
                        }
                        
                        // 学分分布
                        Section("training_plan.credit_distribution".localized) {
                            CreditDistributionRow(label: "training_plan.required_credits".localized, credits: plan.requiredCredits, total: plan.totalCredits, color: .blue)
                            CreditDistributionRow(label: "training_plan.elective_credits".localized, credits: plan.electiveCredits, total: plan.totalCredits, color: .orange)
                            CreditDistributionRow(label: "training_plan.practice_credits".localized, credits: plan.practiceCredits, total: plan.totalCredits, color: .green)
                        }
                        
                        // 学期选择器
                        Section {
                            Picker("training_plan.semester".localized, selection: $selectedSemester) {
                                ForEach(plan.coursesBySemester.keys.sorted(), id: \.self) { semester in
                                    Text(String(format: "training_plan.semester_number".localized, semester)).tag(semester)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        
                        // 课程列表
                        if let courses = plan.coursesBySemester[selectedSemester] {
                            Section("training_plan.semester_courses".localized) {
                                ForEach(courses) { course in
                                    PlanCourseRow(course: course)
                                }
                                
                                // 学期学分统计
                                HStack {
                                    Text("training_plan.semester_total".localized)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    Text(String(format: "training_plan.credits_format".localized, courses.reduce(0) { $0 + $1.credits }))
                                        .font(.subheadline)
                                        .fontWeight(.bold)
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                        
                        // 培养目标
                        if let objectives = plan.objectives, !objectives.isEmpty {
                            Section("training_plan.objectives".localized) {
                                Text(objectives)
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("training_plan.no_plan".localized, systemImage: "doc.text")
                    } description: {
                        Text("training_plan.no_plan_desc".localized)
                    }
                }
            }
            .teachingRefreshError(errorMessage, hasCachedData: planData != nil, isLoading: isLoading) {
                Task { await loadTrainingPlan() }
            }
            .navigationTitle("training_plan.title".localized)
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(macOS)
                if !serviceEmbeddedNavigation {
                    ToolbarItem(placement: .cancellationAction) {
                        if #available(iOS 26.0, macOS 26.0, visionOS 2, *) {
                            Button(role: .cancel) {
                                dismiss()
                            }
                        } else {
                            Button("common.close".localized) {
                                dismiss()
                            }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(action: {
                            Task { await loadTrainingPlan() }
                        }) {
                            Label("common.refresh".localized, systemImage: "arrow.clockwise")
                        }

                        Button(action: { clearTrainingPlanCache() }) {
                            Label("training_plan.clear_cache".localized, systemImage: "trash")
                        }

                        Button(action: { exportPlan() }) {
                            Label("training_plan.export".localized, systemImage: "square.and.arrow.up")
                        }
                        .disabled(true)
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                #else
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("common.close".localized) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button(action: {
                            Task { await loadTrainingPlan() }
                        }) {
                            Label("common.refresh".localized, systemImage: "arrow.clockwise")
                        }

                        Button(action: { clearTrainingPlanCache() }) {
                            Label("training_plan.clear_cache".localized, systemImage: "trash")
                        }

                        Button(action: { exportPlan() }) {
                            Label("training_plan.export".localized, systemImage: "square.and.arrow.up")
                        }
                        .disabled(true)
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                #endif
            }
        }
        .task {
            await loadCachedThenRefresh()
        }
    }
    
    // MARK: - Private Methods

    /// 优先展示本地缓存，再后台静默刷新
    private func loadCachedThenRefresh() async {
        if planData == nil,
           let cached = TrainingPlanDiskCache.load(studentNumber: settings.username ?? "") {
            apply(cached)
        }
        await loadTrainingPlan()
    }
    
    private func loadTrainingPlan() async {
        let hasData = planData != nil
        if !hasData {
            isLoading = true
        }
        errorMessage = nil
        
        do {
            let plan = try await settings.performJwqywxOperation { app in
                try await app.getTrainingPlan(forceRefresh: true)
            }
            apply(plan)
            isLoading = false
        } catch {
            isLoading = false
            if error is CancellationError { return }
            self.errorMessage = TeachingErrorPresentation.message(for: error)
            print("TrainingPlan error: \(error)")
        }
    }

    private func apply(_ plan: TrainingPlan) {
        self.planData = plan
        let semesters = plan.coursesBySemester.keys.sorted()
        if !semesters.contains(selectedSemester) {
            self.selectedSemester = semesters.first ?? 1
        }
        if let studentNumber = settings.username {
            TrainingPlanDiskCache.save(plan, studentNumber: studentNumber)
        }
    }

    private func clearTrainingPlanCache() {
#if canImport(CCZUKit)
        if let app = settings.jwqywxApplication {
            app.clearTrainingPlanCache()
            app.deleteTrainingPlanDiskCache()
        }
        if let studentNumber = settings.username {
            TrainingPlanDiskCache.remove(studentNumber: studentNumber)
        }
        planData = nil
        Task { await loadTrainingPlan() }
#endif
    }
    
    private func exportPlan() {
        // TODO: 实现导出功能
        print("Export training plan")
    }
}

// 使用 CCZUKit 的模型类型

/// 信息行视图
struct TrainingPlanInfoRow: View {
    let label: String
    let value: String
    
    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
        }
    }
}

/// 学分分布行视图
struct CreditDistributionRow: View {
    let label: String
    let credits: Double
    let total: Double
    let color: Color
    
    var percentage: Double {
        guard total > 0 else { return 0 }
        return credits / total
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(.subheadline)
                Spacer()
                Text(String(format: "training_plan.credits_format".localized, credits))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                HStack(spacing: 0) {
                    Text(verbatim: "(")
                    Text(percentage, format: .percent.precision(.fractionLength(1)))
                    Text(verbatim: ")")
                }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                    
                    Rectangle()
                        .fill(color)
                        .frame(width: geometry.size.width * percentage)
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
        }
        .padding(.vertical, 4)
    }
}

/// 计划课程行视图
struct PlanCourseRow: View {
    let course: PlanCourse
    
    var typeColor: Color {
        switch course.type {
        case .required: return .blue
        case .elective: return .orange
        case .practice: return .green
        }
    }
    
    var localizedTypeText: String {
        switch course.type {
        case .required:
            return NSLocalizedString("training_plan.type.required", comment: "")
        case .elective:
            return NSLocalizedString("training_plan.type.elective", comment: "")
        case .practice:
            return NSLocalizedString("training_plan.type.practice", comment: "")
        }
    }
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(course.name)
                    .font(.headline)
                
                HStack(spacing: 8) {
                    Text(course.code)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    if let teacher = course.teacher {
                        Text(teacher)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            
            Spacer()
            
            VStack(alignment: .trailing, spacing: 4) {
                Text(String(format: "training_plan.credits_format".localized, course.credits))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                
                Text(localizedTypeText)
                    .font(.caption2)
                    .foregroundStyle(typeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(typeColor.opacity(0.1))
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    TrainingPlanView()
        .environment(AppSettings())
}
